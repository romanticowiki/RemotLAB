// Aviso "El laboratorio ya está disponible" tras pulsar Encender.
//
// La espera real la hace un servicio de Android que estas pruebas no pueden
// ejecutar. Aquí se comprueba lo que sí es de Dart: cuándo se pide el permiso,
// cuándo se arranca y cuándo se cancela la espera, qué dice la pantalla en
// cada caso y que la tarjeta de Cuenta no ofrezca interruptores sin efecto.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'ayudas_supabase.dart';
import 'package:aula_remota/pantallas.dart';

class _Vigia extends VigiaLaboratorio {
  final bool concede;
  final bool arranca;
  final List<String> llamadas = [];
  Uri? urlEstado;
  String? tokenEnviado;

  _Vigia({this.concede = true, this.arranca = true});

  @override
  Future<bool> pedirPermiso() async {
    llamadas.add('permiso');
    return concede;
  }

  @override
  Future<bool> vigilar({required Uri estado, required String token}) async {
    llamadas.add('vigilar');
    urlEstado = estado;
    tokenEnviado = token;
    return arranca;
  }

  @override
  Future<void> cancelar() async => llamadas.add('cancelar');
}

Widget _app(Widget hijo, {double escala = 1}) => MaterialApp(
  theme: temaAulaRemota(false),
  builder: (c, h) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
    child: h!,
  ),
  home: hijo,
);

Widget _panel(
  _Vigia vigia, {
  int statusLambda = 200,
  bool apagado = true,
  EstadoAula? datos,
}) => PanelNuevo(
  api: Api(
    'https://lab.pruebas.local',
    'token-de-sesion',
    cliente: MockClient(
      (_) async => http.Response(
        jsonEncode({'estado': 'pending'}),
        statusLambda,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    ),
  ),
  vigilancia: vigia,
  cargarAlIniciar: false,
  servidorApagadoInicial: apagado,
  datosIniciales: datos,
  onSesionCaducada: (_) async {},
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://lab.pruebas.local';
    ajustes.token = 'token-de-sesion';
    ajustes.usuario = 'admin';
    sesionAdminSupabase();
    ajustes.lambdaUrl = 'https://lambda.pruebas.local/control';
    ajustes.avisoEncendido = true;
  });

  group('Encender', () {
    testWidgets(
      'no pide permiso al abrir; lo pide al pulsar y arranca la espera',
      (tester) async {
        final vigia = _Vigia();
        await tester.pumpWidget(_app(_panel(vigia)));
        expect(vigia.llamadas, isEmpty);

        await tester.tap(find.byKey(const Key('encender')));
        await tester.pump();
        await tester.pump();

        expect(vigia.llamadas, ['permiso', 'vigilar']);
        expect(
          vigia.urlEstado.toString(),
          'https://lab.pruebas.local/api/v1/estado',
        );
        expect(vigia.tokenEnviado, 'token-de-sesion');
        expect(
          find.textContaining('Puedes guardar el teléfono'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('sin permiso la pantalla sigue y lo dice sin llamarlo error', (
      tester,
    ) async {
      final vigia = _Vigia(concede: false);
      await tester.pumpWidget(_app(_panel(vigia)));

      await tester.tap(find.byKey(const Key('encender')));
      await tester.pump();
      await tester.pump();

      expect(vigia.llamadas, ['permiso']);
      expect(find.text('Encendiendo el servidor'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(
        find.textContaining('Sin permiso de notificaciones'),
        findsOneWidget,
      );
      expect(find.textContaining('Puedes guardar el teléfono'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('con el aviso apagado en Cuenta no pide permiso ni vigila', (
      tester,
    ) async {
      ajustes.avisoEncendido = false;
      final vigia = _Vigia();
      await tester.pumpWidget(_app(_panel(vigia)));

      await tester.tap(find.byKey(const Key('encender')));
      await tester.pump();
      await tester.pump();

      expect(vigia.llamadas, isEmpty);
      expect(find.text('Encendiendo el servidor'), findsOneWidget);
      expect(find.textContaining('Deja esta pantalla abierta'), findsOneWidget);
      expect(find.textContaining('Sin permiso'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('si la Lambda rechaza el encendido no queda nada esperando', (
      tester,
    ) async {
      final vigia = _Vigia();
      await tester.pumpWidget(_app(_panel(vigia, statusLambda: 500)));

      await tester.tap(find.byKey(const Key('encender')));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(vigia.llamadas, ['permiso']);
      expect(find.textContaining('Puedes guardar el teléfono'), findsNothing);
      expect(find.byKey(const Key('encender')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('si Android no deja iniciar el servicio no promete el aviso', (
      tester,
    ) async {
      final vigia = _Vigia(arranca: false);
      await tester.pumpWidget(_app(_panel(vigia)));

      await tester.tap(find.byKey(const Key('encender')));
      await tester.pump();
      await tester.pump();

      expect(vigia.llamadas, ['permiso', 'vigilar']);
      expect(find.textContaining('Puedes guardar el teléfono'), findsNothing);
      expect(find.textContaining('Deja esta pantalla abierta'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('con el servidor activo no ofrece controles de energía', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final vigia = _Vigia();
      await tester.pumpWidget(
        _app(_panel(vigia, apagado: false, datos: const EstadoAula())),
      );

      expect(find.text('Servidor del laboratorio'), findsOneWidget);
      expect(find.text('Apagar'), findsNothing);
      expect(find.text('Reiniciar'), findsNothing);
      expect(find.byKey(const Key('encender')), findsNothing);
      expect(vigia.llamadas, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a 320 px con texto al 130 % no se corta', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final vigia = _Vigia(concede: false);
      await tester.pumpWidget(_app(_panel(vigia), escala: 1.3));
      await tester.tap(find.byKey(const Key('encender')));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Tarjeta "Avisarme cuando" de Cuenta', () {
    Future<void> abrir(WidgetTester tester, {double escala = 1}) async {
      tester.view.physicalSize = const Size(320, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(PantallaCuenta(onCerrarSesion: () async {}), escala: escala),
      );
    }

    testWidgets(
      'el administrador tiene un interruptor y los demás avisos se dicen en texto',
      (tester) async {
        await abrir(tester, escala: 1.3);
        expect(
          find.text('El laboratorio esté disponible tras encenderlo'),
          findsOneWidget,
        );
        // Los dos interruptores de antes no hacían nada: ya no existen.
        expect(find.text('Un servicio necesite atención'), findsNothing);
        expect(find.text('Se bloquee un acceso'), findsNothing);
        expect(find.byType(Switch), findsOneWidget);
        expect(find.textContaining('llegarán más adelante'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('el interruptor guarda y se puede apagar', (tester) async {
      await abrir(tester);
      expect(ajustes.avisoEncendido, isTrue);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(ajustes.avisoEncendido, isFalse);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('quien no puede encender no ve un interruptor sin efecto', (
      tester,
    ) async {
      sesionGuacamole('maestro');
      await abrir(tester);
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('llegarán más adelante'), findsOneWidget);
    });
  });

  group('VigiaLaboratorio (canal con Android)', () {
    const canal = MethodChannel('mx.uteq.aula_remota/vigilancia');
    final mensajes =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => mensajes.setMockMethodCallHandler(canal, null));

    test(
      'manda dirección, token, servicios necesarios, plazo e intervalo',
      () async {
        MethodCall? recibida;
        mensajes.setMockMethodCallHandler(canal, (llamada) async {
          recibida = llamada;
          return true;
        });
        final ok = await const VigiaLaboratorio().vigilar(
          estado: Uri.parse('https://lab.pruebas.local/api/v1/estado'),
          token: 'tk',
        );
        expect(ok, isTrue);
        expect(recibida!.method, 'vigilar');
        final args = recibida!.arguments as Map;
        expect(args['url'], 'https://lab.pruebas.local/api/v1/estado');
        expect(args['token'], 'tk');
        expect(args['plazo_seg'], 600);
        expect(args['intervalo_seg'], 15);
        expect(args['claves'], VigiaLaboratorio.clavesNecesarias);
        // No basta con que la máquina esté encendida: hacen falta la puerta,
        // el portal, el traductor, la base de datos y los escritorios.
        expect(
          VigiaLaboratorio.clavesNecesarias,
          containsAll(['guacamole_web', 'guacd', 'guacamole_db', 'vnc']),
        );
      },
    );

    test('un fallo del canal es "no", nunca una excepción', () async {
      mensajes.setMockMethodCallHandler(canal, (_) async {
        throw PlatformException(code: 'x');
      });
      const vigia = VigiaLaboratorio();
      expect(await vigia.pedirPermiso(), isFalse);
      expect(
        await vigia.vigilar(estado: Uri.parse('https://x.test/'), token: 't'),
        isFalse,
      );
      await vigia.cancelar();
    });

    test('sin implementación nativa tampoco lanza', () async {
      const vigia = VigiaLaboratorio();
      expect(await vigia.pedirPermiso(), isFalse);
      await vigia.cancelar();
    });
  });
}
