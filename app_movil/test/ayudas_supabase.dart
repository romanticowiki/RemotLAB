// Ayudas compartidas por las pruebas del acceso con Supabase.
//
// Dobles al estilo del resto de la carpeta: nada de red ni de SDK. La pasarela
// falsa sustituye a supabase_flutter; el resto del acceso (el orden de las
// comprobaciones, el alias, el almacen) es el codigo real.

import 'dart:async';

import 'package:aula_remota/acceso_supabase.dart';
import 'package:aula_remota/nucleo.dart';

/// Los 12 permisos del catalogo (6 sembrados + 6 de la migracion 08).
const todosLosPermisos = [
  'app.acceder',
  'infraestructura.consultar',
  'infraestructura.encender',
  'infraestructura.apagar',
  'infraestructura.reiniciar',
  'auditoria.consultar',
  'escritorios.observar',
  'sesiones.expulsar',
  'sesiones.readmitir',
  'sesiones.congelar',
  'sesiones.descongelar',
  'avisos.reconocer',
];

/// Deja el singleton `ajustes` como una sesion de administrador de Supabase.
void sesionAdminSupabase({Iterable<String> permisos = todosLosPermisos}) {
  ajustes.origen = 'supabase';
  ajustes.rol = 'admin';
  ajustes.permisos = permisos.toSet();
}

/// Sesion de Guacamole (maestro o alumno): sin origen de Supabase.
void sesionGuacamole(String rol) {
  ajustes.origen = 'guacamole';
  ajustes.rol = rol;
  ajustes.permisos = {};
}

/// Fila de `mi_sesion` tal como la devuelve PostgREST.
Map<String, Object?> filaMiSesion({
  String correo = '2023371230@uteq.edu.mx',
  bool habilitado = true,
  List<String> roles = const ['admin'],
  List<String> permisos = todosLosPermisos,
}) => {
  'usuario_id': 'b89c4d63-cf34-4587-9e50-56f98d6a9db0',
  'correo': correo,
  'nombre_completo': 'Admin de pruebas',
  'habilitado': habilitado,
  'roles': roles,
  'permisos': permisos,
};

/// Doble de Supabase. Registra lo que recibe para que las pruebas puedan
/// afirmar, por ejemplo, que la sesion se cerro o que la contrasena no viajo
/// a ningun otro sitio.
class PasarelaFalsa implements PasarelaSupabase {
  /// Correo -> contrasena de las cuentas que existen en Supabase.
  final Map<String, String> cuentas;

  /// Lo que devuelve `mi_sesion`: una lista de filas (vacia = sin perfil).
  Object? respuestaMiSesion;

  /// Si no es nulo, `entrar` lanza esto.
  ErrorAcceso? falloEntrar;

  /// Si no es nulo, `miSesion` lanza esto.
  ErrorAcceso? falloMiSesion;

  /// Sesion guardada que `restaurar` devuelve (null = no hay).
  TokenSupabase? guardada;
  String tokenActual = 'jwt-1';
  int renovaciones = 0;
  bool renovarFalla = false;

  final entradas = <String>[];
  var salidas = 0;
  bool? persistirPedido;
  final _eventos = StreamController<EventoSesion>.broadcast();

  PasarelaFalsa({
    this.cuentas = const {'2023371230@uteq.edu.mx': 'clave-buena'},
    Object? miSesion,
  }) : respuestaMiSesion = miSesion ?? [filaMiSesion()];

  void emitir(EventoSesion e) => _eventos.add(e);

  @override
  Future<TokenSupabase> entrar(
    String correo,
    String contrasena, {
    required bool persistir,
  }) async {
    entradas.add(correo);
    persistirPedido = persistir;
    if (falloEntrar != null) throw falloEntrar!;
    if (cuentas[correo] != contrasena) {
      throw const ErrorAcceso(MotivoAcceso.credenciales, 'invalid_credentials');
    }
    guardada = TokenSupabase(accessToken: tokenActual, correo: correo);
    return guardada!;
  }

  @override
  Future<TokenSupabase?> restaurar() async => guardada;

  @override
  Future<TokenSupabase?> renovar() async {
    renovaciones++;
    if (renovarFalla) return null;
    tokenActual = 'jwt-${renovaciones + 1}';
    guardada = TokenSupabase(
      accessToken: tokenActual,
      correo: guardada?.correo,
    );
    return guardada;
  }

  @override
  Future<Object?> miSesion() async {
    if (falloMiSesion != null) throw falloMiSesion!;
    return respuestaMiSesion;
  }

  @override
  Future<void> salir() async {
    salidas++;
    guardada = null;
  }

  @override
  Stream<EventoSesion> get eventos => _eventos.stream;
}
