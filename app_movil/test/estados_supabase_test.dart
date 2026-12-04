// Estados de interfaz con sesion de administrador (Supabase).
//
// Cada falla se dice como lo que es: maquina apagada, arrancando, API caida,
// control del servidor (Lambda) caido, Supabase caido, telefono sin internet,
// sesion caducada y permisos revocados. Nunca se afirma una causa que no se
// comprobo, y nunca un cero en lugar de un dato que no se sabe.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/acceso_supabase.dart';
import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

const _servidor = 'https://lab.pruebas.local';
const _lambda = 'https://lambda.pruebas.local/control';

/// La red del laboratorio, con cada pieza apagable por separado.
class _Red {
  /// null = la API no contesta (apagada, o red caida).
  int? apiStatus;
  Map<String, Object?> apiCuerpo = const {};

  /// 'stopped' | 'pending' | 'running' | null = la Lambda no contesta.
  String? lambdaEstado;

  /// Si es falso, ningun host contesta: el telefono no tiene internet.
  bool internet = true;
  final accionesLambda = <String>[];
  final autorizaciones = <String?>[];

  http.Client get cliente => MockClient((r) async {
    if (!internet) throw const SocketException('sin internet');
    if (r.url.host == 'lambda.pruebas.local') {
      autorizaciones.add(r.headers['authorization']);
      if (r.method == 'POST') {
        accionesLambda.add((jsonDecode(r.body) as Map)['accion'] as String);
      }
      if (lambdaEstado == null) throw const SocketException('lambda caida');
      if (r.method == 'POST' &&
          (jsonDecode(r.body) as Map)['accion'] == 'encender') {
        lambdaEstado = 'pending';
      }
      return http.Response(
        jsonEncode({'estado': lambdaEstado}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    if (r.url.host.endsWith('supabase.co')) {
      return http.Response('{}', 200);
    }
    if (r.url.path == '/api/v1/salud' || r.url.path == '/api/v1/estado') {
      final s = apiStatus;
      if (s == null) throw const SocketException('api caida');
      return http.Response(
        jsonEncode(s == 200 ? _estadoVivo : apiCuerpo),
        s,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    fail('Peticion inesperada: ${r.method} ${r.url}');
  });
}

const _estadoVivo = <String, Object?>{
  'estado': 'ok',
  'estado_texto': 'Todo en orden',
  'mensaje': 'El laboratorio funciona.',
  'recursos': <String, Object?>{},
  'servicios': <Object>[],
  'sesiones': {'limite': 4, 'activas': 0, 'conexiones': <Object>[]},
  'alertas': <Object>[],
};

const _datos = EstadoAula(
  estado: 'ok',
  estadoTexto: 'Todo en orden',
  mensaje: 'Sin novedades.',
  sesiones: Sesiones(
    limite: 2,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-1',
        activa: true,
        usuario: 'alumno1',
        propietario: 'alumno1',
        puerto: '5902',
        escritorioListo: true,
        estado: 'live',
        estadoTexto: 'En uso',
      ),
    ],
  ),
);

Widget _app(Widget hijo) =>
    MaterialApp(theme: temaAulaRemota(false), home: hijo);

PanelNuevo _panel(
  _Red red, {
  bool cargar = true,
  bool apagado = false,
  EstadoAula? datos,
  int tab = 0,
  Future<String?> Function()? renovar,
  Future<void> Function(String)? alCaducar,
}) => PanelNuevo(
  api: Api(
    _servidor,
    'jwt',
    cliente: red.cliente,
    tokenActual: () => ajustes.token,
    renovar: renovar,
  ),
  cargarAlIniciar: cargar,
  servidorApagadoInicial: apagado,
  datosIniciales: datos,
  tabInicial: tab,
  onSesionCaducada: alCaducar ?? (_) async {},
);

Future<void> _bombear(WidgetTester t, [int veces = 12]) async {
  for (var i = 0; i < veces; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = _servidor;
    ajustes.token = 'jwt';
    ajustes.usuario = '2023371230';
    ajustes.lambdaUrl = _lambda;
    ajustes.refrescoSeg = 3600;
    ajustes.sesionVence = null;
    ajustes.avisoEncendido = false;
    proveedorSesion = null;
    sesionAdminSupabase();
  });

  group('La API no contesta: cada causa se dice distinta', () {
    testWidgets('máquina apagada: lo confirma la Lambda, y ofrece Encender', (
      tester,
    ) async {
      final red = _Red()..lambdaEstado = 'stopped';
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(find.text('El servidor está apagado'), findsOneWidget);
      expect(find.byKey(const Key('encender')), findsOneWidget);
      // La Lambda recibio el JWT de Supabase, no un token propio.
      expect(red.autorizaciones, everyElement('Bearer jwt'));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sin permiso de encender el botón no se pinta', (tester) async {
      sesionAdminSupabase(
        permisos: todosLosPermisos.where(
          (p) => p != 'infraestructura.encender',
        ),
      );
      final red = _Red()..lambdaEstado = 'stopped';
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(find.text('El servidor está apagado'), findsOneWidget);
      expect(find.byKey(const Key('encender')), findsNothing);
      expect(find.textContaining('Pídele al administrador'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('máquina arrancando: lo dice la Lambda (pending)', (
      tester,
    ) async {
      final red = _Red()..lambdaEstado = 'pending';
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(find.text('Encendiendo el servidor'), findsOneWidget);
      expect(find.text('El servidor está apagado'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      '"running" de AWS no es listo: sigue arrancando hasta que la API responda',
      (tester) async {
        final red = _Red()..lambdaEstado = 'stopped';
        await tester.pumpWidget(
          _app(_panel(red, cargar: false, apagado: true)),
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('encender')));
        await _bombear(tester);
        expect(red.accionesLambda, ['encender']);
        expect(find.text('Encendiendo el servidor'), findsOneWidget);

        // AWS ya dice running pero la API todavia no contesta.
        red.lambdaEstado = 'running';
        await tester.pump(const Duration(seconds: 10));
        await _bombear(tester);
        expect(find.text('Encendiendo el servidor'), findsOneWidget);
        expect(find.textContaining('encendida pero la API'), findsNothing);

        // Cuando /estado responde, ya es disponible.
        red.apiStatus = 200;
        await tester.pump(const Duration(seconds: 10));
        await _bombear(tester);
        expect(find.text('Encendiendo el servidor'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('API caída con la máquina encendida: no dice apagado', (
      tester,
    ) async {
      final red = _Red()..lambdaEstado = 'running';
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(
        find.text('La máquina está encendida pero la API no responde'),
        findsOneWidget,
      );
      expect(find.text('El servidor está apagado'), findsNothing);
      expect(find.text('Encendiendo el servidor'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Lambda caída también: no se afirma que esté apagado', (
      tester,
    ) async {
      final red = _Red(); // API y Lambda sin contestar, pero hay internet
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(find.text('No se pudo consultar el servidor'), findsOneWidget);
      expect(find.text('El servidor está apagado'), findsNothing);
      expect(find.byKey(const Key('encender')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('teléfono sin internet: se dice que es el teléfono', (
      tester,
    ) async {
      final red = _Red()..internet = false;
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(find.text('El teléfono no tiene conexión'), findsOneWidget);
      expect(find.text('El servidor está apagado'), findsNothing);
      expect(find.text('No se pudo consultar el servidor'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('con datos viejos en pantalla el aviso dice la causa real', (
      tester,
    ) async {
      final red = _Red()..internet = false;
      await tester.pumpWidget(_app(_panel(red, datos: _datos)));
      await _bombear(tester);

      expect(
        find.textContaining(
          'El teléfono no tiene conexión. Se muestran los últimos datos.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Supabase caído: la API vive, no se culpa a la máquina', (
      tester,
    ) async {
      final red = _Red()
        ..apiStatus = 503
        ..apiCuerpo = {'error': 'x', 'motivo': 'supabase_no_responde'}
        ..lambdaEstado = 'stopped';
      await tester.pumpWidget(_app(_panel(red)));
      await _bombear(tester);

      expect(find.text('El servicio de cuentas no responde'), findsOneWidget);
      expect(find.text('El servidor está apagado'), findsNothing);
      // Ni siquiera se pregunto a la Lambda por la maquina.
      expect(red.accionesLambda, isEmpty);
      expect(red.autorizaciones, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Sesión caducada y permisos revocados', () {
    testWidgets('401 y no se puede renovar: se pide acceso con motivo', (
      tester,
    ) async {
      final red = _Red()
        ..apiStatus = 401
        ..apiCuerpo = {'error': 'JWT vencido'};
      String? motivo;
      var intentos = 0;
      await tester.pumpWidget(
        _app(
          _panel(
            red,
            renovar: () async {
              intentos++;
              return null;
            },
            alCaducar: (m) async => motivo = m,
          ),
        ),
      );
      await _bombear(tester);

      expect(intentos, 1);
      expect(motivo, 'Tu sesión caducó. Inicia sesión de nuevo.');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('401 y se renueva en silencio: la persona no se entera', (
      tester,
    ) async {
      var llamadas = 0;
      String? motivo;
      final cliente = MockClient((r) async {
        llamadas++;
        return r.headers['authorization'] == 'Bearer nuevo'
            ? http.Response(jsonEncode(_estadoVivo), 200)
            : http.Response(jsonEncode({'error': 'vencido'}), 401);
      });
      ajustes.token = 'viejo';
      await tester.pumpWidget(
        _app(
          PanelNuevo(
            api: Api(
              _servidor,
              'viejo',
              cliente: cliente,
              tokenActual: () => ajustes.token,
              renovar: () async {
                ajustes.token = 'nuevo';
                return 'nuevo';
              },
            ),
            onSesionCaducada: (m) async => motivo = m,
          ),
        ),
      );
      await _bombear(tester);

      expect(llamadas, 2);
      expect(motivo, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      '403: se dice que falta permiso y se vuelven a leer los permisos',
      (tester) async {
        final pasarela = PasarelaFalsa(
          miSesion: [
            filaMiSesion(
              permisos: todosLosPermisos
                  .where((p) => p != 'infraestructura.consultar')
                  .toList(),
            ),
          ],
        )..guardada = const TokenSupabase(accessToken: 'jwt');
        proveedorSesion = ServicioAcceso(
          pasarela,
          hayInternet: () async => true,
        );
        final red = _Red()
          ..apiStatus = 403
          ..apiCuerpo = {'error': 'sin_permiso'};
        await tester.pumpWidget(_app(_panel(red)));
        await _bombear(tester);

        expect(
          find.text('Tu cuenta no tiene permiso para esto'),
          findsOneWidget,
        );
        expect(find.text('El servidor está apagado'), findsNothing);
        // Y el estado local ya refleja la revocacion.
        expect(ajustes.puede('infraestructura.consultar'), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      '403 porque la cuenta se deshabilitó: vuelve a Acceso con motivo',
      (tester) async {
        final pasarela = PasarelaFalsa(
          miSesion: [filaMiSesion(habilitado: false)],
        )..guardada = const TokenSupabase(accessToken: 'jwt');
        proveedorSesion = ServicioAcceso(
          pasarela,
          hayInternet: () async => true,
        );
        final red = _Red()
          ..apiStatus = 403
          ..apiCuerpo = {'error': 'sin_permiso'};
        String? motivo;
        await tester.pumpWidget(
          _app(_panel(red, alCaducar: (m) async => motivo = m)),
        );
        await _bombear(tester);
        // El borrado del almacen cifrado es un canal de plataforma sin
        // implementar en pruebas: contesta en el bucle de eventos real.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await _bombear(tester);

        expect(motivo, 'Tu cuenta fue deshabilitada.');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('Un permiso que falta es un botón que no existe', () {
    Future<void> abrir(WidgetTester tester) async {
      await tester.pumpWidget(
        _app(_panel(_Red(), cargar: false, datos: _datos, tab: 2)),
      );
      await tester.pump();
      await tester.tap(find.text('PC-Alumno-1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('con los 12 permisos están las tres acciones', (tester) async {
      await abrir(tester);
      expect(
        find.byKey(const Key('accion-observar-PC-Alumno-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('accion-congelar-PC-Alumno-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('accion-expulsar-PC-Alumno-1')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sin sesiones.expulsar no hay botón Retirar', (tester) async {
      sesionAdminSupabase(
        permisos: todosLosPermisos.where((p) => p != 'sesiones.expulsar'),
      );
      await abrir(tester);
      expect(
        find.byKey(const Key('accion-expulsar-PC-Alumno-1')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('accion-congelar-PC-Alumno-1')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'sin sesiones.congelar ni escritorios.observar solo queda Retirar',
      (tester) async {
        sesionAdminSupabase(
          permisos: todosLosPermisos.where(
            (p) => p != 'sesiones.congelar' && p != 'escritorios.observar',
          ),
        );
        await abrir(tester);
        expect(
          find.byKey(const Key('accion-congelar-PC-Alumno-1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('accion-observar-PC-Alumno-1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('accion-expulsar-PC-Alumno-1')),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('el rol admin sin permisos no concede nada', (tester) async {
      sesionAdminSupabase(permisos: const ['app.acceder']);
      await abrir(tester);
      expect(
        find.byKey(const Key('accion-observar-PC-Alumno-1')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('accion-congelar-PC-Alumno-1')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('accion-expulsar-PC-Alumno-1')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('sin auditoria.consultar la actividad ni se pide', (
      tester,
    ) async {
      sesionAdminSupabase(
        permisos: todosLosPermisos.where((p) => p != 'auditoria.consultar'),
      );
      final red = _Red();
      await tester.pumpWidget(
        _app(_panel(red, cargar: false, datos: _datos, tab: 3)),
      );
      await tester.pump();
      expect(
        find.text('La actividad es solo para maestros y administradores'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Cuenta', () {
    testWidgets('ya no hay campo de token: solo la dirección del control', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(PantallaCuenta(onCerrarSesion: () async {})),
      );
      await tester.pump();
      expect(find.text('Dirección del control (Function URL)'), findsOneWidget);
      expect(find.text('Token de control'), findsNothing);
      expect(find.byIcon(Icons.key_outlined), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('quien no puede usar el control no ve su tarjeta', (
      tester,
    ) async {
      sesionAdminSupabase(permisos: const ['app.acceder']);
      await tester.pumpWidget(
        _app(PantallaCuenta(onCerrarSesion: () async {})),
      );
      await tester.pump();
      expect(find.text('Control del servidor'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
