import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:aula_remota/nucleo.dart';

void main() {
  test('inicia sesion con JSON y sin enviar un bearer anterior', () async {
    late http.Request recibida;
    final cliente = MockClient((request) async {
      recibida = request;
      return http.Response(
        jsonEncode({
          'token': 'temporal',
          'usuario': 'maestro1',
          'rol': 'maestro',
          'vence_en': 43200,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final sesion = await Api(
      'https://lab.aulasremotas.net',
      '',
      cliente: cliente,
    ).iniciarSesion('maestro1', 'secreto');

    expect(recibida.method, 'POST');
    expect(recibida.url.path, '/api/v1/sesion');
    expect(recibida.headers['content-type'], contains('application/json'));
    expect(recibida.headers, isNot(contains('authorization')));
    expect(jsonDecode(recibida.body), {
      'usuario': 'maestro1',
      'contrasena': 'secreto',
    });
    expect(sesion.usuario, 'maestro1');
    expect(sesion.rol, 'maestro');
    expect(sesion.venceEn, 43200);
  });

  test('un 200 que no es un objeto JSON da ApiError, no TypeError', () async {
    for (final cuerpo in ['[]', 'null', '"hola"']) {
      final api = Api(
        'https://lab.aulasremotas.net',
        'token',
        cliente: MockClient((_) async => http.Response(cuerpo, 200)),
      );
      await expectLater(api.estado(), throwsA(isA<ApiError>()));
      await expectLater(api.actividad(), throwsA(isA<ApiError>()));
    }
  });

  test('conserva error y detalle de una respuesta 409', () async {
    final cliente = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'error': 'No se puede congelar',
          'detalle': 'El escritorio ya esta libre.',
        }),
        409,
      ),
    );

    final api = Api(
      'https://lab.aulasremotas.net/api',
      'token',
      cliente: cliente,
    );
    await expectLater(
      api.congelar(actor: 'maestro1', usuario: 'alumno1'),
      throwsA(
        isA<ApiError>()
            .having((e) => e.codigo, 'codigo', 409)
            .having((e) => e.mensaje, 'error', 'No se puede congelar')
            .having((e) => e.pista, 'detalle', 'El escritorio ya esta libre.'),
      ),
    );
  });

  test(
    'las acciones usan POST y parametros en query, nunca en el cuerpo',
    () async {
      late http.Request recibida;
      final cliente = MockClient((request) async {
        recibida = request;
        return http.Response('{}', 200);
      });

      await Api(
        'https://lab.aulasremotas.net',
        'token',
        cliente: cliente,
      ).expulsar(actor: 'maestro1', usuario: 'alumno1', motivo: 'Fin de clase');

      expect(recibida.method, 'POST');
      expect(recibida.url.path, '/api/v1/expulsar');
      expect(recibida.url.queryParameters['quien'], 'maestro1');
      expect(recibida.url.queryParameters['usuario'], 'alumno1');
      expect(recibida.url.queryParameters['motivo'], 'Fin de clase');
      expect(recibida.body, isEmpty);
    },
  );

  test(
    'Lambda recibe JSON, la accion y el JWT de Supabase como Bearer',
    () async {
      late http.Request recibida;
      final cliente = MockClient((request) async {
        recibida = request;
        return http.Response(
          jsonEncode({'estado': 'pending', 'mensaje': 'Encendiendo'}),
          200,
        );
      });

      final respuesta =
          await Api(
            'https://lab.aulasremotas.net',
            'jwt-de-supabase',
            cliente: cliente,
          ).controlarServidor(
            url: 'https://ejemplo.lambda-url.us-east-1.on.aws/',
            accion: 'encender',
          );

      expect(recibida.headers['content-type'], contains('application/json'));
      expect(recibida.headers['authorization'], 'Bearer jwt-de-supabase');
      // El token estatico propio de la Lambda se retiro.
      expect(recibida.headers.containsKey('x-auth-token'), isFalse);
      expect(jsonDecode(recibida.body), {'accion': 'encender'});
      expect(respuesta.estado, 'pending');
    },
  );

  test('un 401 de la Lambda renueva el token y repite una sola vez', () async {
    final vistos = <String?>[];
    final cliente = MockClient((request) async {
      vistos.add(request.headers['authorization']);
      return request.headers['authorization'] == 'Bearer nuevo'
          ? http.Response(jsonEncode({'estado': 'running'}), 200)
          : http.Response(jsonEncode({'error': 'JWT vencido'}), 401);
    });
    var renovaciones = 0;

    final r =
        await Api(
          'https://lab.aulasremotas.net',
          'viejo',
          cliente: cliente,
          renovar: () async {
            renovaciones++;
            return 'nuevo';
          },
        ).controlarServidor(
          url: 'https://ejemplo.lambda-url.us-east-1.on.aws/',
          accion: 'estado',
        );

    expect(r.estado, 'running');
    expect(vistos, ['Bearer viejo', 'Bearer nuevo']);
    expect(renovaciones, 1);
  });

  test('si renovar tampoco sirve, el 401 llega tal cual', () async {
    final cliente = MockClient((_) async => http.Response('{}', 401));
    await expectLater(
      Api(
        'https://lab.aulasremotas.net',
        'viejo',
        cliente: cliente,
        renovar: () async => null,
      ).estado(),
      throwsA(
        isA<ApiError>().having((e) => e.requiereNuevaSesion, '401', true),
      ),
    );
  });

  test('un 403 dice que falta permiso, no "no pudo atender"', () async {
    final cliente = MockClient(
      (_) async => http.Response(jsonEncode({'error': 'sin_permiso'}), 403),
    );
    await expectLater(
      Api('https://lab.aulasremotas.net', 't', cliente: cliente).estado(),
      throwsA(
        isA<ApiError>()
            .having((e) => e.sinPermiso, 'sinPermiso', isTrue)
            .having((e) => e.mensaje, 'mensaje', contains('permiso'))
            .having((e) => e.servidorNoResponde, 'noResponde', isFalse),
      ),
    );
  });

  test(
    'un 503 que declara a Supabase no se confunde con el servidor',
    () async {
      final cliente = MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'x', 'motivo': 'supabase_no_responde'}),
          503,
        ),
      );
      await expectLater(
        Api('https://lab.aulasremotas.net', 't', cliente: cliente).estado(),
        throwsA(
          isA<ApiError>()
              .having((e) => e.supabaseCaido, 'supabaseCaido', isTrue)
              .having((e) => e.servidorNoResponde, 'noResponde', isFalse),
        ),
      );
    },
  );

  test('el token vigente se lee en cada peticion (se renueva solo)', () async {
    var actual = 'a';
    final vistos = <String?>[];
    final cliente = MockClient((r) async {
      vistos.add(r.headers['authorization']);
      return http.Response('{}', 200);
    });
    final api = Api(
      'https://lab.aulasremotas.net',
      'a',
      cliente: cliente,
      tokenActual: () => actual,
    );
    await api.estado();
    actual = 'b';
    await api.estado();
    expect(vistos, ['Bearer a', 'Bearer b']);
  });

  test('un 401 se distingue para cerrar la sesion', () async {
    final cliente = MockClient(
      (_) async =>
          http.Response(jsonEncode({'error': 'Token invalido o ausente'}), 401),
    );

    await expectLater(
      Api(
        'https://lab.aulasremotas.net',
        'caducado',
        cliente: cliente,
      ).estado(),
      throwsA(
        isA<ApiError>()
            .having((e) => e.codigo, 'codigo', 401)
            .having((e) => e.requiereNuevaSesion, 'caducado', isTrue),
      ),
    );
  });

  test('rechaza enviar credenciales por HTTP fuera de loopback', () async {
    final cliente = MockClient((_) async => http.Response('{}', 200));
    await expectLater(
      Api(
        'http://lab.aulasremotas.net',
        '',
        cliente: cliente,
      ).iniciarSesion('maestro1', 'secreto'),
      throwsA(
        isA<ApiError>().having((e) => e.mensaje, 'mensaje', contains('segura')),
      ),
    );
  });

  test(
    'una sesion 200 incompleta se rechaza como respuesta invalida',
    () async {
      final cliente = MockClient(
        (_) async => http.Response(jsonEncode({'usuario': 'maestro1'}), 200),
      );
      await expectLater(
        Api(
          'https://lab.aulasremotas.net',
          '',
          cliente: cliente,
        ).iniciarSesion('maestro1', 'secreto'),
        throwsA(isA<ApiError>()),
      );
    },
  );

  test('una direccion mal formada se convierte en error accionable', () async {
    final cliente = MockClient((_) async => http.Response('{}', 200));
    await expectLater(
      Api('https://%', 'token', cliente: cliente).estado(),
      throwsA(
        isA<ApiError>().having(
          (e) => '${e.mensaje} ${e.pista ?? ''}',
          'texto',
          contains('dirección'),
        ),
      ),
    );
  });

  test('rechaza una URL de escritorio mal formada con ApiError', () async {
    final cliente = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'url': 'https://%',
          'conexion': 'equipo-01',
          'vence_en': 1800,
        }),
        200,
      ),
    );

    await expectLater(
      Api(
        'https://lab.aulasremotas.net',
        'token',
        cliente: cliente,
      ).escritorio('equipo-01'),
      throwsA(
        isA<ApiError>().having(
          (e) => e.mensaje,
          'mensaje',
          'No se pudo abrir el escritorio',
        ),
      ),
    );
  });

  test('urlEstado exige HTTPS: la vigilancia nativa lleva el token', () {
    expect(
      () => Api('http://192.168.1.50:8080', 'jwt').urlEstado,
      throwsA(isA<ApiError>()),
    );
    expect(
      () => Api('192.168.1.50', 'jwt').urlEstado,
      returnsNormally,
      reason: 'sin esquema se asume https',
    );
    expect(
      Api('https://lab.aulasremotas.net', 'jwt').urlEstado.toString(),
      'https://lab.aulasremotas.net/api/v1/estado',
    );
    expect(
      Api('http://localhost:8080', 'jwt').urlEstado.scheme,
      'http',
      reason: 'el loopback de desarrollo sigue permitido',
    );
  });
}
