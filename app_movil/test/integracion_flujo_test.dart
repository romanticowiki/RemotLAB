import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'ayudas_supabase.dart';
import 'package:aula_remota/pantallas.dart';

const _servidor = 'https://lab.pruebas.local';

Map<String, dynamic> _estado({bool congelado = false, int cpu = 42}) => {
  'generado': 1796032800,
  'estado': 'ok',
  'estado_texto': 'Operativo',
  'mensaje': 'Todo funciona bien.',
  'recursos': {
    'cpu': {'por_ciento': cpu},
    'memoria': {'por_ciento': 55, 'usada_mb': 563, 'total_mb': 1024},
    'disco': {'por_ciento': 41, 'usado_gb': 12, 'total_gb': 30},
    'arranque': {'texto': '2 h 14 min'},
  },
  'servicios': [
    {
      'nombre': 'Servidor',
      'clave': 'ec2',
      'estado': 'ok',
      'estado_texto': 'Operativo',
      'direccion': '10.0.77.58',
      'descripcion': 'Máquina del laboratorio.',
      'evento': 'Encendido.',
    },
  ],
  'sesiones': {
    'limite': 2,
    'activas': 1,
    'conexiones': [
      {
        'conexion': 'PC-Alumno-1',
        'id': '3',
        'puerto': '5902',
        'activa': !congelado,
        'usuario': 'alumno1',
        'propietario': 'alumno1',
        'congelado': congelado,
        'escritorio_listo': true,
        'desde': '2026-11-30 17:05:11',
        'desde_texto': 'hace 47 min',
        'estado_texto': congelado ? 'Congelado' : 'En uso',
        'estado': congelado ? 'warn' : 'live',
      },
      {
        'conexion': 'PC-Maestro-1',
        'puerto': '5903',
        'activa': false,
        'congelado': false,
        'escritorio_listo': true,
        'estado_texto': 'Libre',
        'estado': 'mute',
      },
    ],
  },
  'alertas': <Object>[],
};

Widget _app(Widget child) => MaterialApp(
  theme: ThemeData.light().copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: ThemeData.light().colorScheme.copyWith(
      primary: C.brand,
      surface: C.surface,
    ),
    extensions: const [Tono.claro],
  ),
  home: child,
);

Future<void> _esperarWidget(
  WidgetTester tester,
  Finder finder, {
  int intentos = 50,
}) async {
  for (var i = 0; i < intentos && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _bombear(WidgetTester tester, {int veces = 20}) async {
  for (var i = 0; i < veces; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

class _FlujoCompleto extends StatefulWidget {
  final http.Client client;
  const _FlujoCompleto({required this.client});

  @override
  State<_FlujoCompleto> createState() => _FlujoCompletoState();
}

class _FlujoCompletoState extends State<_FlujoCompleto> {
  SesionUsuario? _sesion;

  @override
  Widget build(BuildContext context) {
    final sesion = _sesion;
    if (sesion == null) {
      return PantallaAcceso(
        api: Api(_servidor, '', cliente: widget.client),
        onEntrar: (nueva, _) async {
          ajustes.token = nueva.token;
          ajustes.usuario = nueva.usuario;
          ajustes.rol = nueva.rol;
          if (mounted) setState(() => _sesion = nueva);
        },
      );
    }
    return PanelNuevo(
      api: Api(_servidor, sesion.token, cliente: widget.client),
      onSesionCaducada: (_) async {
        if (mounted) setState(() => _sesion = null);
      },
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'servidor': _servidor});
    ajustes.servidor = _servidor;
    ajustes.token = '';
    ajustes.usuario = '';
    ajustes.rol = '';
    ajustes.origen = '';
    ajustes.permisos = {};
    ajustes.lambdaUrl = '';
    ajustes.refrescoSeg = 3600;
    ajustes.sesionVence = null;
  });

  testWidgets(
    'Acceso → Inicio → Escritorios → Congelar confirma y vuelve a leer estado',
    (tester) async {
      // El acceso mide más que los 600 de alto del banco de pruebas y el botón
      // queda bajo el pliegue; con tamaño de teléfono cabe, como en uso real.
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var congelado = false;
      var lecturas = 0;
      var llamadasCongelar = 0;
      final client = MockClient((request) async {
        if (request.method == 'POST' && request.url.path == '/api/v1/sesion') {
          expect(request.headers['content-type'], contains('application/json'));
          expect(jsonDecode(request.body), {
            'usuario': 'maestro1',
            'contrasena': 'correcta',
          });
          return http.Response(
            jsonEncode({
              'token': 'token-temporal',
              'usuario': 'maestro1',
              'rol': 'maestro',
              'vence_en': 43200,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET' && request.url.path == '/api/v1/estado') {
          lecturas++;
          expect(request.headers['authorization'], 'Bearer token-temporal');
          return http.Response(jsonEncode(_estado(congelado: congelado)), 200);
        }
        if (request.method == 'POST' &&
            request.url.path == '/api/v1/congelar') {
          llamadasCongelar++;
          expect(request.url.queryParameters, {
            'quien': 'maestro1',
            'usuario': 'alumno1',
          });
          expect(request.body, isEmpty);
          congelado = true;
          return http.Response('{}', 200);
        }
        fail('Petición inesperada: ${request.method} ${request.url}');
      });

      await tester.pumpWidget(_app(_FlujoCompleto(client: client)));
      await tester.enterText(
        find.byKey(const Key('campo-usuario')),
        'maestro1',
      );
      await tester.enterText(
        find.byKey(const Key('campo-contrasena')),
        'correcta',
      );
      await tester.tap(find.byKey(const Key('boton-entrar')));
      await _esperarWidget(tester, find.text('Servidor del laboratorio'));

      expect(tester.takeException(), isNull);
      expect(find.text('Servidor del laboratorio'), findsOneWidget);
      expect(lecturas, 1);

      await tester.tap(find.byTooltip('Escritorios'));
      await tester.pump();
      await tester.tap(find.text('PC-Alumno-1'));
      // Igual que con la barra: el primer pump aplica el setState y arranca
      // el AnimatedSize, el segundo lo deja abrir. Con uno solo, la fila
      // existe en el arbol pero mide 0 y el toque cae en el vacio.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('accion-congelar-PC-Alumno-1')));
      // showDialog abre una ruta con transicion: con un solo pump el dialogo
      // aun no esta en pantalla.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('¿Congelar PC-Alumno-1?'), findsOneWidget);
      expect(find.textContaining('sin perder nada'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Congelar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(llamadasCongelar, 1);
      expect(lecturas, 2);
      expect(find.text('Congelado'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('un error inicial enseña error, detalle y permite reintentar', (
    tester,
  ) async {
    var intento = 0;
    final client = MockClient((request) async {
      intento++;
      if (intento == 1) {
        return http.Response(
          jsonEncode({
            'error': 'No se pudo consultar el laboratorio',
            'detalle': 'Comprueba el servicio de supervisión.',
          }),
          502,
        );
      }
      return http.Response(jsonEncode(_estado()), 200);
    });

    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'token', cliente: client),
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await _esperarWidget(
      tester,
      find.text('No se pudo consultar el laboratorio'),
    );
    expect(find.text('No se pudo consultar el laboratorio'), findsOneWidget);
    expect(find.text('Comprueba el servicio de supervisión.'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Reintentar'));
    await _esperarWidget(tester, find.text('Servidor del laboratorio'));
    expect(find.text('Servidor del laboratorio'), findsOneWidget);
    expect(intento, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('al fallar un refresco conserva datos y marca última lectura', (
    tester,
  ) async {
    final client = MockClient(
      (_) async => throw const SocketException('sin red'),
    );
    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'token', cliente: client),
          datosIniciales: EstadoAula.fromJson(_estado()),
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await _esperarWidget(
      tester,
      find.textContaining(
        'El teléfono no tiene conexión. Se muestran los últimos datos.',
      ),
    );

    expect(find.text('Servidor del laboratorio'), findsOneWidget);
    expect(
      find.textContaining(
        'El teléfono no tiene conexión. Se muestran los últimos datos.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Último dato:'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('un 401 solicita volver a Acceso con un motivo claro', (
    tester,
  ) async {
    String? motivo;
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({'error': 'Token inválido', 'detalle': 'Vuelve a entrar.'}),
        401,
      ),
    );
    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'caducado', cliente: client),
          onSesionCaducada: (m) async => motivo = m,
        ),
      ),
    );
    await _bombear(tester);
    expect(motivo, 'Tu sesión caducó. Inicia sesión de nuevo.');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Actividad y Avisos explican sus estados vacíos', (tester) async {
    sesionGuacamole('maestro');
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/actividad');
      return http.Response(jsonEncode({'eventos': <Object>[]}), 200);
    });
    final estado = EstadoAula.fromJson(_estado());

    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'token', cliente: client),
          datosIniciales: estado,
          cargarAlIniciar: false,
          tabInicial: 3,
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await _esperarWidget(
      tester,
      find.text('No hay actividad para este filtro'),
    );
    expect(find.text('No hay actividad para este filtro'), findsOneWidget);

    await tester.tap(find.byTooltip('Avisos'));
    await tester.pump();
    expect(find.text('No hay avisos abiertos'), findsOneWidget);
    expect(
      find.text('El laboratorio no necesita atención ahora.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Sistema y Escritorios no enseñan datos viejos si está apagado', (
    tester,
  ) async {
    var llamadas = 0;
    final client = MockClient((_) async {
      llamadas++;
      fail('No debe consultar una API que vive en el servidor apagado.');
    });
    for (final tab in [1, 2, 3, 4]) {
      await tester.pumpWidget(
        _app(
          PanelNuevo(
            key: ValueKey(tab),
            api: Api(_servidor, 'token', cliente: client),
            cargarAlIniciar: false,
            servidorApagadoInicial: true,
            tabInicial: tab,
            onSesionCaducada: (_) async {},
          ),
        ),
      );
      expect(find.text('El servidor está apagado'), findsOneWidget);
      expect(find.text('Servidor del laboratorio'), findsNothing);
    }
    expect(llamadas, 0);
  });

  testWidgets('una lectura vieja no reemplaza una respuesta más nueva', (
    tester,
  ) async {
    final primera = Completer<http.Response>();
    var llamadas = 0;
    final client = MockClient((_) async {
      llamadas++;
      if (llamadas == 1) return primera.future;
      return http.Response(jsonEncode(_estado(cpu: 77)), 200);
    });
    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'token', cliente: client),
          datosIniciales: EstadoAula.fromJson(_estado(cpu: 5)),
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await tester.pump();

    final refresco = tester.state<RefreshIndicatorState>(
      find.byType(RefreshIndicator).first,
    );
    unawaited(refresco.show());
    await _esperarWidget(tester, find.text('77%'));
    expect(find.text('77%'), findsOneWidget);

    primera.complete(http.Response(jsonEncode(_estado(cpu: 10)), 200));
    await _bombear(tester);
    expect(find.text('77%'), findsOneWidget);
    expect(find.text('10%'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('una sesión vencida no toca la red y explica el cierre', (
    tester,
  ) async {
    ajustes.token = 'vencido';
    ajustes.sesionVence = DateTime.now().subtract(const Duration(seconds: 1));
    var llamadas = 0;
    String? motivo;
    final client = MockClient((_) async {
      llamadas++;
      fail('Una sesión vencida no debe hacer peticiones.');
    });

    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'vencido', cliente: client),
          onSesionCaducada: (m) async => motivo = m,
        ),
      ),
    );
    await tester.pump();

    expect(motivo, 'Tu sesión caducó. Inicia sesión de nuevo.');
    expect(llamadas, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Actividad explica un 403 sin ofrecer reintentos', (
    tester,
  ) async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'error': 'Permiso insuficiente',
          'detalle': 'Tu rol no puede consultar la actividad.',
        }),
        403,
      ),
    );
    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'alumno', cliente: client),
          datosIniciales: EstadoAula.fromJson(_estado()),
          cargarAlIniciar: false,
          tabInicial: 3,
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await _esperarWidget(
      tester,
      find.text(
        'La actividad del laboratorio solo está disponible para maestros y administradores.',
      ),
    );

    expect(find.text('Reintentar'), findsNothing);
    expect(find.text('Todo'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Encender muestra transición indeterminada, no un porcentaje', (
    tester,
  ) async {
    sesionAdminSupabase();
    ajustes.lambdaUrl = 'https://lambda.pruebas.local/control';
    final client = MockClient((request) async {
      expect(request.url.host, 'lambda.pruebas.local');
      expect(request.headers['content-type'], contains('application/json'));
      expect(jsonDecode(request.body), {'accion': 'encender'});
      return http.Response(jsonEncode({'estado': 'pending'}), 200);
    });
    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'token', cliente: client),
          cargarAlIniciar: false,
          servidorApagadoInicial: true,
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('encender')));
    await tester.pump();
    expect(find.text('Encendiendo el servidor'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('durante el refresco conserva el estado anterior', (
    tester,
  ) async {
    final respuesta = Completer<http.Response>();
    final client = MockClient((_) => respuesta.future);
    await tester.pumpWidget(
      _app(
        PanelNuevo(
          api: Api(_servidor, 'token', cliente: client),
          datosIniciales: EstadoAula.fromJson(_estado()),
          onSesionCaducada: (_) async {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Servidor del laboratorio'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    respuesta.complete(http.Response(jsonEncode(_estado()), 200));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
