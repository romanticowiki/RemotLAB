// Acceso cuando el servidor esta apagado.
//
// La cadena que se rompia: con la instancia apagada la API no contestaba, sin
// API no habia sesion, y sin sesion nadie podia encenderla (la puerta que lo
// evitaba era un token estatico compartido, un administrador sin identidad).
//
// Ahora el administrador se autentica contra Supabase, que no vive en la EC2:
// entra con el servidor apagado y enciende desde el panel. Aqui se prueba cada
// eslabon: que el acceso de administrador no toca la API, que el login de
// Guacamole (maestro y alumno) sigue existiendo y dice la verdad cuando no
// contesta, y que caducar conserva la direccion de la Lambda.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/acceso_supabase.dart';
import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ajustes_sesion_test.dart' show SecretosMemoria;
import 'ayudas_supabase.dart';

const _servidor = 'https://lab.pruebas.local';
const _lambda = 'https://lambda.pruebas.local/control';

/// Servidor que no contesta, o que contesta 401 al login. Cuenta las
/// peticiones: con el administrador no tiene que llegar ninguna.
class _Red {
  int statusSesion;
  final peticiones = <String>[];

  _Red({this.statusSesion = 0});

  http.Client get cliente => MockClient((r) async {
    peticiones.add('${r.method} ${r.url.path}');
    if (r.url.path == '/api/v1/sesion') {
      if (statusSesion == 0) throw const SocketException('sin ruta');
      return http.Response(
        jsonEncode({'error': 'Credenciales inválidas'}),
        statusSesion,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    fail('Petición inesperada: ${r.method} ${r.url}');
  });
}

Widget _acceso(
  _Red red,
  ServicioAcceso? acceso, {
  List<SesionUsuario>? entradas,
}) => MaterialApp(
  theme: temaAulaRemota(false),
  home: PantallaAcceso(
    api: Api(_servidor, '', cliente: red.cliente),
    acceso: acceso,
    onEntrar: (s, _) async => entradas?.add(s),
    mensajeInicial: 'Tu sesión caducó. Inicia sesión de nuevo.',
  ),
);

ServicioAcceso _servicio(PasarelaFalsa p) =>
    ServicioAcceso(p, hayInternet: () async => true);

Future<void> _entrar(WidgetTester tester, String usuario, String clave) async {
  await tester.enterText(find.byKey(const Key('campo-usuario')), usuario);
  await tester.enterText(find.byKey(const Key('campo-contrasena')), clave);
  await tester.tap(find.byKey(const Key('boton-entrar')));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = _servidor;
    ajustes.token = '';
    ajustes.usuario = '';
    ajustes.rol = '';
    ajustes.origen = '';
    ajustes.permisos = {};
    ajustes.lambdaUrl = _lambda;
    proveedorSesion = null;
  });

  group('Caducar no es cerrar', () {
    test('al caducar la sesión la dirección de la Lambda sigue ahí', () async {
      final secretos = SecretosMemoria();
      final a = Ajustes(secretos: secretos);
      await a.guardarControlServidor(url: _lambda);
      await a.guardarSesion(
        token: 'sesion',
        usuario: 'maestro1',
        rol: 'maestro',
        mantener: true,
        venceEn: 43200,
      );

      await a.caducarSesion();

      expect(a.token, isEmpty);
      expect(a.usuario, isEmpty);
      expect(a.rol, isEmpty);
      expect(a.sesionVence, isNull);
      expect(a.configurado, isFalse);
      expect(secretos.valores.containsKey('token_sesion'), isFalse);
      // No es un secreto ni es de la sesión: es configuración del teléfono.
      expect(a.lambdaUrl, _lambda);
      expect(a.controlServidorConfigurado, isTrue);
    });

    test('al cerrar sesión a mano no queda ningún secreto', () async {
      final secretos = SecretosMemoria();
      final a = Ajustes(secretos: secretos);
      await a.guardarControlServidor(url: _lambda);
      await a.guardarSesion(
        token: 'sesion',
        usuario: 'maestro1',
        rol: 'maestro',
        mantener: true,
        venceEn: 43200,
      );

      await a.cerrarSesion();

      expect(a.token, isEmpty);
      expect(secretos.valores, isEmpty);
      expect(a.lambdaUrl, _lambda);
    });
  });

  group('El administrador entra con el servidor apagado', () {
    testWidgets('autentica en Supabase y no hace ninguna petición a la API', (
      tester,
    ) async {
      _pantallaAlta(tester);
      final red = _Red();
      final entradas = <SesionUsuario>[];
      await tester.pumpWidget(
        _acceso(red, _servicio(PasarelaFalsa()), entradas: entradas),
      );
      await _entrar(tester, '2023371230', 'clave-buena');

      expect(entradas, hasLength(1));
      expect(entradas.single.origen, 'supabase');
      expect(entradas.single.rol, 'admin');
      expect(entradas.single.permisos, containsAll(todosLosPermisos));
      // El servidor está apagado y no hace falta: ni siquiera se le pregunta.
      expect(red.peticiones, isEmpty);
      expect(find.text('No se pudo conectar'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Acceso con el servidor sin contestar (maestro y alumno)', () {
    testWidgets('lo dice sin afirmar la causa y no ofrece encender nada', (
      tester,
    ) async {
      _pantallaAlta(tester);
      final red = _Red();
      // Sin Supabase en esta instalación: solo existe el login de la API.
      await tester.pumpWidget(_acceso(red, null));
      await _entrar(tester, 'maestro1', 'clave');

      expect(red.peticiones, ['POST /api/v1/sesion']);
      expect(find.text('No se pudo conectar'), findsOneWidget);
      expect(find.byKey(const Key('encender-desde-acceso')), findsNothing);
      expect(find.textContaining('Encender'), findsNothing);
      expect(
        find.textContaining('pídele al administrador del laboratorio'),
        findsOneWidget,
      );
      expect(find.textContaining('confirma que está apagado'), findsNothing);
    });

    testWidgets('con Supabase y el portal sin contestar dice las dos cosas', (
      tester,
    ) async {
      _pantallaAlta(tester);
      final red = _Red();
      // Supabase no conoce a maestro1 y el portal no contesta: no se puede
      // saber si es un maestro con el servidor apagado o un administrador con
      // la contraseña mal, y no se afirma ninguna de las dos.
      await tester.pumpWidget(_acceso(red, _servicio(PasarelaFalsa())));
      await _entrar(tester, 'maestro1', 'clave');

      expect(red.peticiones, ['POST /api/v1/sesion']);
      expect(find.text('No se pudo iniciar sesión'), findsOneWidget);
      expect(find.textContaining('revisa tu contraseña'), findsOneWidget);
      expect(
        find.textContaining('el servidor no contesta ahora'),
        findsOneWidget,
      );
      expect(find.text('Usuario o contraseña incorrectos.'), findsNothing);
      expect(find.byKey(const Key('encender-desde-acceso')), findsNothing);
    });

    testWidgets('una contraseña incorrecta no habla de servidor apagado', (
      tester,
    ) async {
      _pantallaAlta(tester);
      final red = _Red(statusSesion: 401);
      await tester.pumpWidget(_acceso(red, _servicio(PasarelaFalsa())));
      await _entrar(tester, 'maestro1', 'mala');

      expect(find.text('Usuario o contraseña incorrectos.'), findsOneWidget);
      expect(find.textContaining('apagado'), findsNothing);
    });

    testWidgets(
      'un administrador con la contraseña mala y el portal con 401 oye la verdad',
      (tester) async {
        _pantallaAlta(tester);
        final red = _Red(statusSesion: 401);
        await tester.pumpWidget(_acceso(red, _servicio(PasarelaFalsa())));
        await _entrar(tester, '2023371230', 'mala');

        expect(find.text('Usuario o contraseña incorrectos.'), findsOneWidget);
        expect(find.text('No se pudo conectar'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('a 320 px y texto al 130 % no se corta', (tester) async {
      _pantallaAlta(tester, ancho: 320);
      final red = _Red();
      await tester.pumpWidget(
        MaterialApp(
          theme: temaAulaRemota(false),
          builder: (c, h) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(1.3)),
            child: h!,
          ),
          home: PantallaAcceso(
            api: Api(_servidor, '', cliente: red.cliente),
            acceso: _servicio(PasarelaFalsa()),
            onEntrar: (_, _) async {},
          ),
        ),
      );
      await _entrar(tester, 'maestro1', 'clave');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('revisa tu contraseña'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

/// Pantalla alta: aquí no se prueba el desplazamiento, sino el contenido.
void _pantallaAlta(WidgetTester tester, {double ancho = 400}) {
  tester.view.physicalSize = Size(ancho, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}
