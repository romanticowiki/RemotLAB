// Acceso del administrador con Supabase: el alias, el orden de las
// comprobaciones, la sesion guardada y que ningun token acabe en texto claro.
//
// Nada de red ni de SDK: la pasarela es un doble (ayudas_supabase.dart). El
// resto es el codigo de produccion.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/acceso_supabase.dart';
import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ajustes_sesion_test.dart' show SecretosMemoria, SecretosRotos;
import 'ayudas_supabase.dart';

ServicioAcceso _servicio(PasarelaFalsa p, {bool internet = true}) =>
    ServicioAcceso(p, hayInternet: () async => internet);

Future<ErrorAcceso> _falla(Future<Object?> Function() f) async {
  try {
    await f();
  } on ErrorAcceso catch (e) {
    return e;
  }
  fail('Tenia que lanzar ErrorAcceso');
}

/// Todo lo que hay en SharedPreferences, como texto, para buscar tokens.
Future<String> _volcadoPrefs() async {
  final p = await SharedPreferences.getInstance();
  return p.getKeys().map((k) => '$k=${p.get(k)}').join('\n');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    proveedorSesion = null;
    ajustes.origen = '';
    ajustes.permisos = {};
    ajustes.rol = '';
    ajustes.token = '';
    ajustes.usuario = '';
  });

  group('El alias: usuario a correo', () {
    test('sin arroba se añade el dominio', () {
      expect(
        correoDesdeUsuario('2023371230', dominio: 'uteq.edu.mx'),
        '2023371230@uteq.edu.mx',
      );
    });

    test('con arroba se devuelve tal cual', () {
      expect(
        correoDesdeUsuario('2023371230@uteq.edu.mx'),
        '2023371230@uteq.edu.mx',
      );
      expect(correoDesdeUsuario('a@otro.com'), 'a@otro.com');
    });

    test('recorta espacios y pasa a minúsculas, con y sin arroba', () {
      expect(
        correoDesdeUsuario('  Maestro1 ', dominio: 'uteq.edu.mx'),
        'maestro1@uteq.edu.mx',
      );
      expect(correoDesdeUsuario('  ADMIN@UTEQ.EDU.MX  '), 'admin@uteq.edu.mx');
    });

    test('vacío o solo espacios devuelve cadena vacía', () {
      expect(correoDesdeUsuario(''), '');
      expect(correoDesdeUsuario('   '), '');
    });

    test('el dominio por omisión es el de la UTEQ y es configurable', () {
      expect(dominioCorreo, 'uteq.edu.mx');
      expect(correoDesdeUsuario('x', dominio: '@otra.edu'), 'x@otra.edu');
    });

    test('solo es del dominio quien termina en @dominio', () {
      expect(esCorreoDelDominio('a@uteq.edu.mx'), isTrue);
      expect(esCorreoDelDominio('a@otro.com'), isFalse);
      expect(esCorreoDelDominio('a@uteq.edu.mx.malo.com'), isFalse);
      expect(esCorreoDelDominio(''), isFalse);
    });
  });

  group('Tras autenticar: perfil, habilitado, rol admin, app.acceder', () {
    test(
      'un administrador completo entra con rol admin y sus permisos',
      () async {
        final p = PasarelaFalsa();
        final s = await _servicio(
          p,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true);

        expect(s.origen, 'supabase');
        expect(s.rol, 'admin');
        expect(s.usuario, '2023371230');
        expect(s.token, 'jwt-1');
        expect(s.permisos, containsAll(todosLosPermisos));
        expect(p.salidas, 0);
      },
    );

    test(
      'credenciales malas: credenciales, y no se llama a mi_sesion',
      () async {
        final p = PasarelaFalsa();
        final e = await _falla(
          () => _servicio(
            p,
          ).iniciar('2023371230@uteq.edu.mx', 'mala', mantener: true),
        );
        expect(e.motivo, MotivoAcceso.credenciales);
        expect(e.aApiError().codigo, 401);
      },
    );

    test('usuario sin rol admin: sin acceso y se cierra la sesión', () async {
      final p = PasarelaFalsa(
        miSesion: [filaMiSesion(roles: const [], permisos: const [])],
      );
      final e = await _falla(
        () => _servicio(
          p,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
      );
      expect(e.motivo, MotivoAcceso.sinRolAdmin);
      expect(e.esSinAcceso, isTrue);
      expect(p.salidas, 1, reason: 'cierra la sesion de Supabase');
      // "Sin acceso", no un error de red.
      final ui = e.aApiError();
      expect(ui.mensaje, 'Sin acceso');
      expect(ui.servidorNoResponde, isFalse);
      expect(ui.sinRespuesta, isFalse);
    });

    test('admin deshabilitado: sin acceso y se cierra la sesión', () async {
      final p = PasarelaFalsa(miSesion: [filaMiSesion(habilitado: false)]);
      final e = await _falla(
        () => _servicio(
          p,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
      );
      expect(e.motivo, MotivoAcceso.deshabilitado);
      expect(p.salidas, 1);
    });

    test('sin perfil (mi_sesion devuelve []): sin acceso', () async {
      final p = PasarelaFalsa(miSesion: <Object>[]);
      final e = await _falla(
        () => _servicio(
          p,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
      );
      expect(e.motivo, MotivoAcceso.sinPerfil);
      expect(p.salidas, 1);
    });

    test(
      'sin app.acceder: sin acceso aunque tenga rol y otros permisos',
      () async {
        final p = PasarelaFalsa(
          miSesion: [
            filaMiSesion(
              permisos: todosLosPermisos
                  .where((x) => x != 'app.acceder')
                  .toList(),
            ),
          ],
        );
        final e = await _falla(
          () => _servicio(
            p,
          ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
        );
        expect(e.motivo, MotivoAcceso.sinPermiso);
        expect(p.salidas, 1);
      },
    );

    test(
      'el orden es perfil, habilitado, rol, permiso: manda el primero',
      () async {
        // Deshabilitado Y sin rol Y sin permiso: se dice "deshabilitado".
        final p = PasarelaFalsa(
          miSesion: [
            filaMiSesion(
              habilitado: false,
              roles: const [],
              permisos: const [],
            ),
          ],
        );
        final e = await _falla(
          () => _servicio(
            p,
          ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
        );
        expect(e.motivo, MotivoAcceso.deshabilitado);
      },
    );

    test(
      'también acepta mi_sesion como objeto suelto y valida igual',
      () async {
        final p = PasarelaFalsa(miSesion: filaMiSesion(roles: const ['otro']));
        final e = await _falla(
          () => _servicio(
            p,
          ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
        );
        expect(e.motivo, MotivoAcceso.sinRolAdmin);
      },
    );

    test('un "habilitado" que no es true literal no habilita', () async {
      final fila = filaMiSesion()..['habilitado'] = 'true';
      final p = PasarelaFalsa(miSesion: [fila]);
      final e = await _falla(
        () => _servicio(
          p,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
      );
      expect(e.motivo, MotivoAcceso.deshabilitado);
    });

    test('mi_sesion sin respuesta con internet: Supabase caído', () async {
      final p = PasarelaFalsa()
        ..falloMiSesion = const ErrorAcceso(MotivoAcceso.sinRespuesta);
      final e = await _falla(
        () => _servicio(
          p,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
      );
      expect(e.motivo, MotivoAcceso.supabaseCaido);
      expect(e.aApiError().supabaseCaido, isTrue);
      // No se queda una sesion a medias.
      expect(p.salidas, 1);
    });

    test('sin respuesta y sin internet: es el teléfono, no Supabase', () async {
      final p = PasarelaFalsa()
        ..falloEntrar = const ErrorAcceso(MotivoAcceso.sinRespuesta);
      final e = await _falla(
        () => _servicio(
          p,
          internet: false,
        ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true),
      );
      expect(e.motivo, MotivoAcceso.sinInternet);
      expect(e.aApiError().motivo, 'sin_internet');
      expect(e.aApiError().supabaseCaido, isFalse);
    });
  });

  group('El formulario', () {
    Widget app(PasarelaFalsa p, List<SesionUsuario> entradas) => MaterialApp(
      theme: temaAulaRemota(false),
      home: PantallaAcceso(
        acceso: _servicio(p),
        // Si algo llegara a la API, la prueba fallaria: no hay cliente.
        api: Api('https://lab.pruebas.local', ''),
        onEntrar: (s, _) async => entradas.add(s),
      ),
    );

    Future<void> entrar(WidgetTester t, String usuario, String clave) async {
      await t.enterText(find.byKey(const Key('campo-usuario')), usuario);
      await t.enterText(find.byKey(const Key('campo-contrasena')), clave);
      await t.tap(find.byKey(const Key('boton-entrar')));
      await t.pump();
      await t.pump();
      await t.pump();
    }

    void alta(WidgetTester t) {
      t.view.physicalSize = const Size(400, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      ajustes.servidor = 'https://lab.pruebas.local';
    }

    testWidgets(
      'el alias llega a Supabase ya resuelto, sin espacios ni mayúsculas',
      (tester) async {
        alta(tester);
        final p = PasarelaFalsa();
        final entradas = <SesionUsuario>[];
        await tester.pumpWidget(app(p, entradas));
        await entrar(tester, '  2023371230 ', 'clave-buena');

        expect(p.entradas, ['2023371230@uteq.edu.mx']);
        expect(entradas.single.rol, 'admin');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('con el correo completo y mayúsculas llega igual', (
      tester,
    ) async {
      alta(tester);
      final p = PasarelaFalsa();
      await tester.pumpWidget(app(p, []));
      await entrar(tester, '2023371230@UTEQ.edu.mx', 'clave-buena');
      expect(p.entradas, ['2023371230@uteq.edu.mx']);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('el campo se sigue llamando Usuario', (tester) async {
      alta(tester);
      await tester.pumpWidget(app(PasarelaFalsa(), []));
      expect(find.text('Usuario'), findsOneWidget);
      expect(find.textContaining('correo'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('"Mantener la sesión" desmarcado llega como persistir=false', (
      tester,
    ) async {
      alta(tester);
      final p = PasarelaFalsa();
      await tester.pumpWidget(app(p, []));
      await tester.tap(find.text('Mantener la sesión abierta'));
      await tester.pump();
      await entrar(tester, '2023371230', 'clave-buena');
      expect(p.persistirPedido, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('usuario sin rol: "Sin acceso", no un error de red', (
      tester,
    ) async {
      alta(tester);
      final p = PasarelaFalsa(
        miSesion: [filaMiSesion(roles: const [], permisos: const [])],
      );
      final entradas = <SesionUsuario>[];
      await tester.pumpWidget(app(p, entradas));
      await entrar(tester, '2023371230', 'clave-buena');

      expect(entradas, isEmpty);
      expect(find.text('Sin acceso'), findsOneWidget);
      expect(find.text('No se pudo conectar'), findsNothing);
      expect(
        find.textContaining('administrador del laboratorio'),
        findsWidgets,
      );
      expect(p.salidas, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'admin deshabilitado: "Sin acceso" y no cae al login de la API',
      (tester) async {
        alta(tester);
        final p = PasarelaFalsa(miSesion: [filaMiSesion(habilitado: false)]);
        await tester.pumpWidget(app(p, []));
        await entrar(tester, '2023371230', 'clave-buena');

        expect(find.text('Sin acceso'), findsOneWidget);
        expect(find.textContaining('deshabilitada'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('Supabase caído y teléfono sin internet se dicen distinto', (
      tester,
    ) async {
      alta(tester);
      final caido = PasarelaFalsa()
        ..falloEntrar = const ErrorAcceso(MotivoAcceso.sinRespuesta);
      await tester.pumpWidget(app(caido, []));
      await entrar(tester, '2023371230', 'clave-buena');
      expect(find.text('El servicio de cuentas no responde'), findsOneWidget);
      expect(find.text('El teléfono no tiene conexión'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());

      await tester.pumpWidget(
        MaterialApp(
          theme: temaAulaRemota(false),
          home: PantallaAcceso(
            acceso: _servicio(caido, internet: false),
            api: Api('https://lab.pruebas.local', ''),
            onEntrar: (_, _) async {},
          ),
        ),
      );
      await entrar(tester, '2023371230', 'clave-buena');
      expect(find.text('El teléfono no tiene conexión'), findsOneWidget);
      expect(find.text('El servicio de cuentas no responde'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('La sesión en Ajustes', () {
    Future<(Ajustes, SecretosMemoria)> conSesion({
      bool mantener = true,
      List<String> permisos = todosLosPermisos,
    }) async {
      final secretos = SecretosMemoria();
      final a = Ajustes(secretos: secretos);
      await a.guardarSesion(
        token: 'jwt-secreto-1',
        usuario: '2023371230',
        rol: 'admin',
        mantener: mantener,
        venceEn: 3600,
        origen: 'supabase',
        permisos: permisos,
      );
      return (a, secretos);
    }

    test(
      'el token NUNCA va a SharedPreferences, ni en claro ni troceado',
      () async {
        final (a, secretos) = await conSesion();
        final volcado = await _volcadoPrefs();

        expect(volcado, isNot(contains('jwt-secreto-1')));
        expect(volcado, isNot(contains('jwt')));
        // Lo unico que se guarda de la identidad no es secreto.
        expect(volcado, contains('origen_sesion=supabase'));
        expect(volcado, contains('usuario=2023371230'));
        // Ni Ajustes escribe el token en el almacen de secretos: lo hace el SDK
        // en su propia clave, tampoco en preferencias.
        expect(secretos.valores.containsKey('token_sesion'), isFalse);
        expect(a.token, 'jwt-secreto-1');
        expect(a.sesionVence, isNull, reason: 'lo renueva el SDK, no un reloj');
        expect(a.sesionCaducada, isFalse);
      },
    );

    test(
      'la contraseña no existe en ningún sitio: no hay dónde guardarla',
      () async {
        await conSesion();
        final volcado = await _volcadoPrefs();
        expect(volcado, isNot(contains('clave-buena')));
        expect(volcado.toLowerCase(), isNot(contains('contrasena')));
      },
    );

    test(
      'el almacén de Supabase usa el almacén seguro, no preferencias',
      () async {
        final secretos = SecretosMemoria();
        final almacen = AlmacenSesionSupabase(secretos);
        await almacen.persistSession('{"access_token":"jwt-secreto-1"}');

        expect(secretos.valores[AlmacenSesionSupabase.clave], contains('jwt'));
        expect(await almacen.hasAccessToken(), isTrue);
        expect(await _volcadoPrefs(), isNot(contains('jwt')));

        await almacen.removePersistedSession();
        expect(secretos.valores, isEmpty);
        expect(await almacen.hasAccessToken(), isFalse);
      },
    );

    test('sin "mantener la sesión" el almacén no escribe nada', () async {
      final secretos = SecretosMemoria();
      final almacen = AlmacenSesionSupabase(secretos)..persistir = false;
      await almacen.persistSession('{"access_token":"jwt-secreto-1"}');
      expect(secretos.valores, isEmpty);
    });

    test(
      'un almacén roto no hace fallar al SDK ni degrada a texto claro',
      () async {
        final almacen = AlmacenSesionSupabase(SecretosRotos());
        await almacen.persistSession('x');
        expect(await almacen.accessToken(), isNull);
        expect(await almacen.hasAccessToken(), isFalse);
        await almacen.removePersistedSession();
      },
    );

    test('sin mantener la sesión no se guarda ni la identidad', () async {
      final (a, _) = await conSesion(mantener: false);
      final volcado = await _volcadoPrefs();
      expect(volcado, isNot(contains('origen_sesion')));
      expect(volcado, isNot(contains('permisos')));
      expect(a.token, 'jwt-secreto-1');
    });

    test('puede(): con Supabase manda mi_sesion, sin excepciones', () async {
      final (a, _) = await conSesion(
        permisos: const ['app.acceder', 'infraestructura.consultar'],
      );
      expect(a.puede('infraestructura.consultar'), isTrue);
      expect(a.puede('infraestructura.encender'), isFalse);
      expect(a.puede('sesiones.expulsar'), isFalse);
      // El rol "admin" por si solo no concede nada.
      expect(a.rol, 'admin');
    });

    test('un maestro de Guacamole nunca puede encender la máquina', () async {
      final a = Ajustes(secretos: SecretosMemoria());
      await a.guardarSesion(
        token: 't',
        usuario: 'maestro1',
        rol: 'maestro',
        mantener: false,
        venceEn: 60,
      );
      expect(a.esSupabase, isFalse);
      expect(a.puede('sesiones.expulsar'), isTrue);
      expect(a.puede('infraestructura.encender'), isFalse);
      expect(a.puede('infraestructura.apagar'), isFalse);
    });

    test(
      'una sesión de Guacamole guardada como admin se degrada a maestro al restaurar',
      () async {
        SharedPreferences.setMockInitialValues({
          'mantener_sesion': true,
          'usuario': 'viejo',
          'rol': 'admin',
        });
        final secretos = SecretosMemoria()..valores['token_sesion'] = 't';
        final a = Ajustes(secretos: secretos);
        await a.cargar();
        expect(a.rol, 'maestro');
      },
    );

    test(
      'la sesión restaurada vuelve con su token y permisos frescos',
      () async {
        final (_, secretos) = await conSesion(permisos: const ['app.acceder']);
        final p = PasarelaFalsa()
          ..guardada = const TokenSupabase(
            accessToken: 'jwt-restaurado',
            correo: '2023371230@uteq.edu.mx',
          );
        proveedorSesion = _servicio(p);

        final b = Ajustes(secretos: secretos);
        await b.cargar();

        expect(b.cargado, isTrue);
        expect(b.esSupabase, isTrue);
        expect(b.token, 'jwt-restaurado');
        expect(b.rol, 'admin');
        expect(b.configurado, isFalse, reason: 'servidor vacio en pruebas');
        // Los permisos son los de AHORA, no los que se guardaron.
        expect(b.permisos, containsAll(todosLosPermisos));
        expect(b.avisoAcceso, isNull);
        expect(await _volcadoPrefs(), isNot(contains('jwt-restaurado')));
      },
    );

    test(
      'restaurada pero revocada: se cierra con motivo y se limpia',
      () async {
        final (_, secretos) = await conSesion();
        final p = PasarelaFalsa(miSesion: [filaMiSesion(habilitado: false)])
          ..guardada = const TokenSupabase(accessToken: 'jwt-restaurado');
        proveedorSesion = _servicio(p);

        final b = Ajustes(secretos: secretos);
        await b.cargar();

        expect(b.token, isEmpty);
        expect(b.esSupabase, isFalse);
        expect(b.avisoAcceso, 'Tu cuenta fue deshabilitada.');
        expect(p.salidas, 1);
        expect(await _volcadoPrefs(), isNot(contains('origen_sesion')));
      },
    );

    test(
      'restaurada sin sesión en el SDK: pide acceso explicando que caducó',
      () async {
        final (_, secretos) = await conSesion();
        proveedorSesion = _servicio(PasarelaFalsa()); // guardada = null

        final b = Ajustes(secretos: secretos);
        await b.cargar();

        expect(b.token, isEmpty);
        expect(b.avisoAcceso, 'Tu sesión caducó. Inicia sesión de nuevo.');
      },
    );

    test(
      'restaurada con Supabase caído: sigue la sesión local con los últimos permisos',
      () async {
        final (_, secretos) = await conSesion(
          permisos: const ['app.acceder', 'infraestructura.consultar'],
        );
        final p = PasarelaFalsa()
          ..guardada = const TokenSupabase(accessToken: 'jwt-local')
          ..falloMiSesion = const ErrorAcceso(MotivoAcceso.sinRespuesta);
        proveedorSesion = _servicio(p);

        final b = Ajustes(secretos: secretos);
        await b.cargar();

        expect(b.token, 'jwt-local');
        expect(b.avisoAcceso, isNull);
        expect(b.permisos, {'app.acceder', 'infraestructura.consultar'});
        expect(p.salidas, 0, reason: 'no se cierra por no poder comprobar');
      },
    );

    test('sin Supabase en esta instalación no se inventa una sesión', () async {
      final (_, secretos) = await conSesion();
      proveedorSesion = null;
      final b = Ajustes(secretos: secretos);
      await b.cargar();
      expect(b.token, isEmpty);
    });
  });

  group('Renovación, caducidad y cierre', () {
    Future<(Ajustes, PasarelaFalsa)> activa() async {
      final p = PasarelaFalsa();
      proveedorSesion = _servicio(p);
      final a = Ajustes(secretos: SecretosMemoria());
      final s = await _servicio(
        p,
      ).iniciar('2023371230@uteq.edu.mx', 'clave-buena', mantener: true);
      await a.guardarSesion(
        token: s.token,
        usuario: s.usuario,
        rol: s.rol,
        mantener: true,
        venceEn: s.venceEn,
        origen: s.origen,
        permisos: s.permisos,
      );
      return (a, p);
    }

    test('el token renovado por el SDK reemplaza al viejo', () async {
      final (a, p) = await activa();
      expect(a.token, 'jwt-1');
      p.emitir(const EventoSesion(TipoEventoSesion.renovada, 'jwt-2'));
      await Future<void>.delayed(Duration.zero);
      expect(a.token, 'jwt-2');
      expect(await _volcadoPrefs(), isNot(contains('jwt-2')));
    });

    test('renovarToken() pide uno nuevo y lo adopta', () async {
      final (a, p) = await activa();
      final nuevo = await a.renovarToken();
      expect(nuevo, 'jwt-2');
      expect(a.token, 'jwt-2');
      expect(p.renovaciones, 1);
    });

    test('si no se puede renovar, el token se queda y devuelve nulo', () async {
      final (a, p) = await activa();
      p.renovarFalla = true;
      expect(await a.renovarToken(), isNull);
      expect(a.token, 'jwt-1');
    });

    test('un cierre automático (refresh inválido) limpia y explica', () async {
      final (a, p) = await activa();
      p.emitir(const EventoSesion(TipoEventoSesion.cerrada));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(a.token, isEmpty);
      expect(a.esSupabase, isFalse);
      expect(a.permisos, isEmpty);
      expect(a.avisoAcceso, 'Tu sesión caducó. Inicia sesión de nuevo.');
      expect(await _volcadoPrefs(), isNot(contains('origen_sesion')));
    });

    test('cerrar sesión a mano cierra Supabase y no deja nada', () async {
      final (a, p) = await activa();
      await a.cerrarSesion();

      expect(p.salidas, 1);
      expect(a.token, isEmpty);
      expect(a.usuario, isEmpty);
      expect(a.rol, isEmpty);
      expect(a.permisos, isEmpty);
      expect(a.avisoAcceso, isNull);
      expect(await _volcadoPrefs(), isNot(contains('2023371230')));
    });

    test('tras cerrar, un evento tardío no resucita nada', () async {
      final (a, p) = await activa();
      await a.cerrarSesion();
      p.emitir(const EventoSesion(TipoEventoSesion.renovada, 'jwt-fantasma'));
      await Future<void>.delayed(Duration.zero);
      expect(a.token, isEmpty);
    });

    test('revisarPermisos: perder un permiso solo quita ese botón', () async {
      final (a, p) = await activa();
      p.respuestaMiSesion = [
        filaMiSesion(
          permisos: todosLosPermisos
              .where((x) => x != 'sesiones.expulsar')
              .toList(),
        ),
      ];
      expect(await a.revisarPermisos(), isTrue);
      expect(a.puede('sesiones.expulsar'), isFalse);
      expect(a.puede('sesiones.congelar'), isTrue);
      expect(a.token, isNotEmpty);
    });

    test(
      'revisarPermisos: una cuenta deshabilitada cierra la sesión con motivo',
      () async {
        final (a, p) = await activa();
        p.respuestaMiSesion = [filaMiSesion(habilitado: false)];
        expect(await a.revisarPermisos(), isFalse);
        expect(a.token, isEmpty);
        expect(a.avisoAcceso, 'Tu cuenta fue deshabilitada.');
      },
    );

    test('revisarPermisos con Supabase caído no cierra ni inventa', () async {
      final (a, p) = await activa();
      p.falloMiSesion = const ErrorAcceso(MotivoAcceso.sinRespuesta);
      expect(await a.revisarPermisos(), isTrue);
      expect(a.token, 'jwt-1');
      expect(a.permisos, containsAll(todosLosPermisos));
    });
  });

  group('Lo que se retiró', () {
    test(
      'ya no existe el token de la Lambda: se borra el que dejó una instalación anterior',
      () async {
        final secretos = SecretosMemoria()..valores['lambda_token'] = 'viejo';
        final a = Ajustes(secretos: secretos);
        await a.cargar();
        expect(secretos.valores.containsKey('lambda_token'), isFalse);
      },
    );
  });
}
