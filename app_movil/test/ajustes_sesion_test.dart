import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/nucleo.dart';

class SecretosMemoria implements AlmacenSecretos {
  final valores = <String, String>{};

  @override
  Future<void> borrar(String clave) async => valores.remove(clave);

  @override
  Future<String?> leer(String clave) async => valores[clave];

  @override
  Future<void> escribir(String clave, String valor) async {
    valores[clave] = valor;
  }
}

class SecretosRotos implements AlmacenSecretos {
  @override
  Future<void> borrar(String clave) => throw StateError('sin almacén');

  @override
  Future<String?> leer(String clave) => throw StateError('sin almacén');

  @override
  Future<void> escribir(String clave, String valor) =>
      throw StateError('sin almacén');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('una sesion recordada guarda el token solo en almacen seguro', () async {
    final secretos = SecretosMemoria();
    final ajustes = Ajustes(secretos: secretos);

    await ajustes.guardarSesion(
      token: 'token-sensible',
      usuario: 'maestro1',
      rol: 'maestro',
      mantener: true,
      venceEn: 43200,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().map((k) => prefs.get(k).toString()),
      isNot(contains('token-sensible')),
    );
    expect(secretos.valores['token_sesion'], 'token-sensible');
    expect(ajustes.token, 'token-sensible');
  });

  test('una sesion no recordada solo vive en memoria', () async {
    final secretos = SecretosMemoria();
    final ajustes = Ajustes(secretos: secretos);

    await ajustes.guardarSesion(
      token: 'temporal',
      usuario: 'admin',
      rol: 'admin',
      mantener: false,
      venceEn: 43200,
    );

    expect(secretos.valores, isEmpty);
    expect(ajustes.token, 'temporal');
  });

  test('cerrar sesion borra identidad y token persistido', () async {
    final secretos = SecretosMemoria();
    final ajustes = Ajustes(secretos: secretos);
    await ajustes.guardarSesion(
      token: 'temporal',
      usuario: 'admin',
      rol: 'admin',
      mantener: true,
      venceEn: 43200,
    );

    await ajustes.guardarControlServidor(
      url: 'https://ejemplo.lambda-url.us-east-1.on.aws/',
    );
    await ajustes.cerrarSesion();

    expect(ajustes.token, isEmpty);
    expect(ajustes.usuario, isEmpty);
    expect(secretos.valores, isEmpty);
  });

  test(
    'si el almacén seguro falla la app termina de cargar sin secretos',
    () async {
      final ajustes = Ajustes(secretos: SecretosRotos());
      await ajustes.cargar();
      expect(ajustes.cargado, isTrue);
      expect(ajustes.token, isEmpty);
    },
  );

  test(
    'si falla el almacén seguro el inicio continúa solo en memoria',
    () async {
      final ajustes = Ajustes(secretos: SecretosRotos());

      await ajustes.guardarSesion(
        token: 'temporal',
        usuario: 'admin',
        rol: 'admin',
        mantener: true,
        venceEn: 43200,
      );

      final prefs = await SharedPreferences.getInstance();
      expect(ajustes.token, 'temporal');
      expect(ajustes.usuario, 'admin');
      expect(ajustes.rol, 'admin');
      expect(ajustes.mantenerSesion, isFalse);
      expect(prefs.getBool('mantener_sesion'), isFalse);
      expect(prefs.getString('usuario'), isNull);
      expect(prefs.getString('rol'), isNull);
      expect(
        prefs.getKeys().map((k) => prefs.get(k).toString()),
        isNot(contains('temporal')),
      );
    },
  );

  test('un borrado seguro fallido no bloquea el cierre de sesión', () async {
    final ajustes = Ajustes(secretos: SecretosRotos());
    await ajustes.guardarSesion(
      token: 'temporal',
      usuario: 'admin',
      rol: 'admin',
      mantener: false,
      venceEn: 43200,
    );

    await ajustes.cerrarSesion();

    expect(ajustes.token, isEmpty);
    expect(ajustes.usuario, isEmpty);
    expect(ajustes.rol, isEmpty);
  });

  test(
    'la migración elimina el token legado aunque el keystore falle',
    () async {
      SharedPreferences.setMockInitialValues({'token': 'legado-en-claro'});
      final ajustes = Ajustes(secretos: SecretosRotos());

      await ajustes.cargar();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('token'), isFalse);
      expect(ajustes.token, isEmpty);
    },
  );

  test('una sesión recordada conserva y restaura su vencimiento', () async {
    final secretos = SecretosMemoria();
    final origen = Ajustes(secretos: secretos);
    await origen.guardarSesion(
      token: 'recordado',
      usuario: 'maestro1',
      rol: 'maestro',
      mantener: true,
      venceEn: 43200,
    );

    final restaurado = Ajustes(secretos: secretos);
    await restaurado.cargar();

    expect(restaurado.token, 'recordado');
    expect(restaurado.sesionVence, isNotNull);
    expect(restaurado.sesionCaducada, isFalse);
  });

  test(
    'una sesión restaurada vencida queda marcada para explicar el cierre',
    () async {
      final secretos = SecretosMemoria()..valores['token_sesion'] = 'vencido';
      SharedPreferences.setMockInitialValues({
        'mantener_sesion': true,
        'usuario': 'maestro1',
        'rol': 'maestro',
        'sesion_vence_ms': DateTime.now()
            .subtract(const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      });

      final restaurado = Ajustes(secretos: secretos);
      await restaurado.cargar();

      expect(restaurado.token, 'vencido');
      expect(restaurado.sesionCaducada, isTrue);
    },
  );
}
