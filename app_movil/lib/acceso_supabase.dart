// ============================================================================
// Acceso del administrador con Supabase Auth.
//
// El administrador se autentica contra Supabase, no contra la API de la EC2.
// Así puede entrar aunque la instancia esté apagada, que era el círculo que
// había que romper: sin API no había sesión, y sin sesión no había forma de
// encenderla.
//
// Tres capas, de abajo arriba:
//
//   PasarelaSupabase   lo mínimo que se pide al SDK (entrar, renovar, salir,
//                      mi_sesion). La real habla con supabase_flutter; en las
//                      pruebas se sustituye por un doble.
//   ServicioAcceso     la regla: tras autenticar se llama a `mi_sesion` y se
//                      comprueba EN ESTE ORDEN perfil, habilitado, rol admin y
//                      permiso app.acceder. Si falla cualquiera se cierra la
//                      sesión de Supabase y se dice "sin acceso", no "error de
//                      red".
//   correoDesdeUsuario el alias: se teclea 2023371230 y se autentica
//                      2023371230@uteq.edu.mx.
//
// La contraseña nunca se guarda. La sesión (con su token de renovación) la
// guarda el SDK, pero en el almacén cifrado del sistema y no en
// SharedPreferences: ver [AlmacenSesionSupabase].
//
// Una firma válida no es una autorización. El JWT dice quién eres; lo que
// puedes hacer sale de `mi_sesion` en el momento, porque pudo revocarse.
// ============================================================================

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'nucleo.dart';

/// Datos públicos por diseño: la clave publicable no concede nada por sí sola
/// (las políticas de la base mandan) y cualquier valor dentro del APK es
/// recuperable. Se pueden cambiar al compilar.
const supabaseUrl = String.fromEnvironment(
  'AR_SUPABASE_URL',
  defaultValue: 'https://dhhwqxlrzimtiawosyrs.supabase.co',
);
const supabaseClave = String.fromEnvironment(
  'AR_SUPABASE_KEY',
  defaultValue: 'sb_publishable__gUGa612juoaft34Xa5GGw_9I3jrS56',
);

/// Dominio que se añade al usuario que se teclea sin arroba. Es configuración,
/// no un secreto.
const dominioCorreo = String.fromEnvironment(
  'AR_DOMINIO_CORREO',
  defaultValue: 'uteq.edu.mx',
);

// ---------------------------------------------------------------- el alias

/// El formulario pide "Usuario"; Supabase autentica un correo.
///
/// - recorta espacios y pasa a minúsculas
/// - si contiene `@`, se devuelve tal cual
/// - si no, `entrada@dominio`
/// - entrada vacía: cadena vacía (el formulario ya la valida)
String correoDesdeUsuario(String entrada, {String dominio = dominioCorreo}) {
  final limpia = entrada.trim().toLowerCase();
  if (limpia.isEmpty) return '';
  if (limpia.contains('@')) return limpia;
  return '$limpia@${_dominioLimpio(dominio)}';
}

/// ¿El correo es del dominio configurado? Si lo es, la app prueba Supabase.
bool esCorreoDelDominio(String correo, {String dominio = dominioCorreo}) =>
    correo.endsWith('@${_dominioLimpio(dominio)}');

String _dominioLimpio(String dominio) {
  final d = dominio.trim().toLowerCase();
  return d.startsWith('@') ? d.substring(1) : d;
}

String _parteLocal(String correo) {
  final i = correo.indexOf('@');
  return i <= 0 ? correo : correo.substring(0, i);
}

// ---------------------------------------------------------------- errores

enum MotivoAcceso {
  /// Supabase rechazó usuario o contraseña.
  credenciales,

  /// Autenticó, pero no hay perfil en la base.
  sinPerfil,
  deshabilitado,
  sinRolAdmin,
  sinPermiso,

  /// Hay internet y Supabase no contesta.
  supabaseCaido,

  /// No hay internet en el teléfono.
  sinInternet,

  /// Interno de la pasarela: no hubo respuesta. [ServicioAcceso] lo convierte
  /// en [supabaseCaido] o [sinInternet] según lo que diga una sonda de red.
  sinRespuesta,
  limite,
  sesionCaducada,

  /// Supabase no está inicializado en esta instalación.
  noDisponible,
  desconocido,
}

class ErrorAcceso implements Exception {
  final MotivoAcceso motivo;
  final String detalle;
  const ErrorAcceso(this.motivo, [this.detalle = '']);

  /// La cuenta existe y autenticó, pero la app no la deja pasar. Es "sin
  /// acceso", nunca un error de red.
  bool get esSinAcceso =>
      motivo == MotivoAcceso.sinPerfil ||
      motivo == MotivoAcceso.deshabilitado ||
      motivo == MotivoAcceso.sinRolAdmin ||
      motivo == MotivoAcceso.sinPermiso;

  /// Texto para Acceso cuando esta causa cierra una sesión que ya existía.
  String get avisoCierre => switch (motivo) {
    MotivoAcceso.deshabilitado => 'Tu cuenta fue deshabilitada.',
    MotivoAcceso.sinPerfil ||
    MotivoAcceso.sinRolAdmin ||
    MotivoAcceso.sinPermiso => 'Tu cuenta ya no tiene acceso a la app.',
    _ => 'Tu sesión caducó. Inicia sesión de nuevo.',
  };

  /// Lo que ve la persona. Reutiliza [ApiError] para no inventar otro widget
  /// de error: `_MensajeError` ya sabe pintarlo.
  ApiError aApiError() => switch (motivo) {
    MotivoAcceso.credenciales => ApiError(
      'Usuario o contraseña incorrectos.',
      null,
      401,
    ),
    MotivoAcceso.sinPerfil => ApiError(
      'Sin acceso',
      'Tu cuenta no tiene perfil en el laboratorio. Pídele al administrador que la dé de alta.',
      403,
    ),
    MotivoAcceso.deshabilitado => ApiError(
      'Sin acceso',
      'Tu cuenta está deshabilitada.',
      403,
    ),
    MotivoAcceso.sinRolAdmin => ApiError(
      'Sin acceso',
      'Tu cuenta no es de administrador del laboratorio.',
      403,
    ),
    MotivoAcceso.sinPermiso => ApiError(
      'Sin acceso',
      'Tu cuenta no tiene permiso para usar la app.',
      403,
    ),
    MotivoAcceso.supabaseCaido => ApiError.conMotivo(
      'El servicio de cuentas no responde',
      'No es tu teléfono ni el laboratorio: es el servicio que valida las cuentas. Inténtalo de nuevo en unos minutos.',
      503,
      'supabase_no_responde',
    ),
    MotivoAcceso.sinInternet => ApiError.conMotivo(
      'El teléfono no tiene conexión',
      'Comprueba tu internet e inténtalo de nuevo.',
      null,
      'sin_internet',
    ),
    MotivoAcceso.limite => ApiError(
      'Demasiados intentos',
      'Espera un momento antes de volver a intentarlo.',
      429,
    ),
    MotivoAcceso.sesionCaducada => ApiError(
      'Tu sesión caducó',
      'Inicia sesión de nuevo.',
      401,
    ),
    MotivoAcceso.noDisponible => ApiError(
      'El acceso de administrador no está disponible',
      'Esta instalación no pudo iniciar el servicio de cuentas.',
    ),
    _ => ApiError(
      'No se pudo iniciar sesión',
      'Inténtalo de nuevo en un momento.',
    ),
  };

  @override
  String toString() => 'ErrorAcceso(${motivo.name}: $detalle)';
}

// ---------------------------------------------------------------- el perfil

/// Lo que devuelve el RPC `mi_sesion`.
class PerfilSupabase {
  final String? correo;
  final bool habilitado;
  final List<String> roles;
  final List<String> permisos;
  const PerfilSupabase({
    this.correo,
    required this.habilitado,
    required this.roles,
    required this.permisos,
  });

  /// PostgREST devuelve una lista de filas: vacía si no hay perfil. Acepta
  /// también un objeto suelto. `null` = no hay perfil.
  static PerfilSupabase? desdeRespuesta(Object? crudo) {
    Object? fila = crudo;
    if (crudo is List) {
      if (crudo.isEmpty) return null;
      fila = crudo.first;
    }
    if (fila == null) return null;
    if (fila is! Map) {
      throw const ErrorAcceso(
        MotivoAcceso.desconocido,
        'mi_sesion devolvio algo inesperado',
      );
    }
    List<String> lista(Object? v) =>
        v is List ? v.whereType<String>().toList() : <String>[];
    return PerfilSupabase(
      correo: fila['correo'] is String ? fila['correo'] as String : null,
      // Un valor que no sea literalmente `true` NO habilita.
      habilitado: fila['habilitado'] == true,
      roles: lista(fila['roles']),
      permisos: lista(fila['permisos']),
    );
  }

  /// Las cuatro comprobaciones, en orden. La primera que falla manda.
  static void validar(PerfilSupabase? perfil) {
    if (perfil == null) {
      throw const ErrorAcceso(MotivoAcceso.sinPerfil, 'sin perfil');
    }
    if (!perfil.habilitado) {
      throw const ErrorAcceso(MotivoAcceso.deshabilitado, 'deshabilitado');
    }
    if (!perfil.roles.contains('admin')) {
      throw const ErrorAcceso(MotivoAcceso.sinRolAdmin, 'sin rol admin');
    }
    if (!perfil.permisos.contains('app.acceder')) {
      throw const ErrorAcceso(MotivoAcceso.sinPermiso, 'falta app.acceder');
    }
  }
}

// ---------------------------------------------------------------- pasarela

class TokenSupabase {
  final String accessToken;

  /// Segundo (época Unix) en que vence el access token. 0 si no se sabe.
  final int venceEpoca;
  final String? correo;
  const TokenSupabase({
    required this.accessToken,
    this.venceEpoca = 0,
    this.correo,
  });
}

/// Lo mínimo que la app necesita del SDK. Lanza [ErrorAcceso] con
/// [MotivoAcceso.credenciales], [MotivoAcceso.sinRespuesta],
/// [MotivoAcceso.supabaseCaido], [MotivoAcceso.limite],
/// [MotivoAcceso.sesionCaducada], [MotivoAcceso.noDisponible] o
/// [MotivoAcceso.desconocido]; nada más.
abstract class PasarelaSupabase {
  Future<TokenSupabase> entrar(
    String correo,
    String contrasena, {
    required bool persistir,
  });

  /// La sesión guardada, o nulo si no hay.
  Future<TokenSupabase?> restaurar();

  /// Renueva el access token. Nulo si no se pudo.
  Future<TokenSupabase?> renovar();

  /// Respuesta cruda de `POST /rest/v1/rpc/mi_sesion` con el JWT de la sesión.
  Future<Object?> miSesion();

  /// Cierra la sesión en este teléfono. No lanza.
  Future<void> salir();

  Stream<EventoSesion> get eventos;
}

// ---------------------------------------------------------------- servicio

class ServicioAcceso implements ProveedorSesion {
  final PasarelaSupabase _pasarela;
  final Future<bool> Function() _hayInternet;

  ServicioAcceso(
    this._pasarela, {
    Future<bool> Function()? hayInternet,
    DateTime Function()? ahora,
  }) : _hayInternet = hayInternet ?? _sondaPredeterminada,
       _ahora = ahora ?? DateTime.now;

  final DateTime Function() _ahora;

  /// Sondas para saber si el teléfono tiene internet: la API y la Lambda.
  /// Cualquier respuesta HTTP, aunque sea un error, prueba que hay red.
  static Future<bool> _sondaPredeterminada() {
    final api = Api(ajustes.servidor, '');
    final sondas = <Uri>[];
    try {
      sondas.add(api.urlSalud);
    } catch (_) {
      // Sin dirección del servidor configurada.
    }
    final lambda = Uri.tryParse(ajustes.lambdaUrl);
    if (lambda != null && lambda.hasAuthority) sondas.add(lambda);
    if (sondas.isEmpty) return Future.value(false);
    return api.hayInternet(sondas);
  }

  /// Autentica, comprueba `mi_sesion` y devuelve la sesión. Si falla algo tras
  /// autenticar, la sesión de Supabase se cierra antes de lanzar.
  Future<SesionUsuario> iniciar(
    String correo,
    String contrasena, {
    required bool mantener,
  }) async {
    final TokenSupabase token;
    try {
      token = await _pasarela.entrar(correo, contrasena, persistir: mantener);
    } on ErrorAcceso catch (e) {
      throw await _clasificar(e);
    }
    try {
      final perfil = await _perfil();
      return _sesion(token, perfil, correo);
    } on ErrorAcceso catch (e) {
      await salir();
      throw await _clasificar(e);
    }
  }

  @override
  Future<ResultadoSesion> restaurar() async {
    final TokenSupabase? token;
    try {
      token = await _pasarela.restaurar();
    } on ErrorAcceso {
      return const ResultadoSesion(sinComprobar: true);
    }
    if (token == null) {
      return const ResultadoSesion(
        aviso: 'Tu sesión caducó. Inicia sesión de nuevo.',
      );
    }
    return _comprobar(token);
  }

  @override
  Future<ResultadoSesion> revisar() async {
    final TokenSupabase? token;
    try {
      token = await _pasarela.restaurar();
    } on ErrorAcceso {
      return const ResultadoSesion(sinComprobar: true);
    }
    if (token == null) {
      return const ResultadoSesion(
        aviso: 'Tu sesión caducó. Inicia sesión de nuevo.',
      );
    }
    return _comprobar(token);
  }

  Future<ResultadoSesion> _comprobar(TokenSupabase token) async {
    try {
      final perfil = await _perfil();
      return ResultadoSesion(sesion: _sesion(token, perfil, token.correo));
    } on ErrorAcceso catch (e) {
      if (e.esSinAcceso ||
          e.motivo == MotivoAcceso.sesionCaducada ||
          e.motivo == MotivoAcceso.credenciales) {
        await salir();
        return ResultadoSesion(aviso: e.avisoCierre);
      }
      // Supabase o la red no contestaron: la sesión local sigue, con los
      // últimos permisos conocidos. No se inventa que se cerró.
      return ResultadoSesion(
        sesion: SesionUsuario(
          token: token.accessToken,
          usuario: _parteLocal(token.correo ?? ''),
          rol: 'admin',
          venceEn: _venceEn(token),
          origen: 'supabase',
        ),
        sinComprobar: true,
      );
    }
  }

  Future<PerfilSupabase> _perfil() async {
    final perfil = PerfilSupabase.desdeRespuesta(await _pasarela.miSesion());
    PerfilSupabase.validar(perfil);
    return perfil!;
  }

  SesionUsuario _sesion(
    TokenSupabase token,
    PerfilSupabase perfil,
    String? correoTecleado,
  ) => SesionUsuario(
    token: token.accessToken,
    usuario: _parteLocal(perfil.correo ?? token.correo ?? correoTecleado ?? ''),
    // Es el único camino que da este rol.
    rol: 'admin',
    venceEn: _venceEn(token),
    origen: 'supabase',
    permisos: List.unmodifiable(perfil.permisos),
  );

  int _venceEn(TokenSupabase t) {
    if (t.venceEpoca <= 0) return 3600;
    final faltan = t.venceEpoca - _ahora().millisecondsSinceEpoch ~/ 1000;
    return faltan < 1 ? 1 : faltan;
  }

  /// "No hubo respuesta" puede ser el teléfono o Supabase. Con una sonda se
  /// separa: si algo contesta, hay internet y el caído es Supabase.
  Future<ErrorAcceso> _clasificar(ErrorAcceso e) async {
    if (e.motivo != MotivoAcceso.sinRespuesta) return e;
    final hayRed = await _hayInternet();
    return ErrorAcceso(
      hayRed ? MotivoAcceso.supabaseCaido : MotivoAcceso.sinInternet,
      e.detalle,
    );
  }

  @override
  Future<String?> renovar() async {
    try {
      return (await _pasarela.renovar())?.accessToken;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> salir() async {
    try {
      await _pasarela.salir();
    } catch (_) {
      // La salida local no depende de que Supabase conteste.
    }
  }

  @override
  Stream<EventoSesion> get eventos => _pasarela.eventos;
}

/// Se asigna en [inicializarAcceso]. Nulo = Supabase no está disponible.
ServicioAcceso? servicioAcceso;

// ---------------------------------------------------------------- SDK real

/// Guarda la sesión de Supabase en el almacén cifrado del sistema.
///
/// El valor por omisión de supabase_flutter es SharedPreferences, que es texto
/// claro en disco: ahí acabarían el access token y, peor, el token de
/// renovación. Con [persistir] en `false` (el usuario desmarcó "Mantener la
/// sesión abierta") no se escribe nada y la sesión vive solo en memoria.
class AlmacenSesionSupabase extends sb.LocalStorage {
  static const clave = 'supabase_sesion';
  final AlmacenSecretos _secretos;
  bool persistir = true;
  AlmacenSesionSupabase(this._secretos);

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async {
    try {
      return (await _secretos.leer(clave)) != null;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> accessToken() async {
    try {
      return await _secretos.leer(clave);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) async {
    if (!persistir) return;
    try {
      await _secretos.escribir(clave, persistSessionString);
    } catch (_) {
      // Sin keystore la sesión sigue en memoria; no se degrada a texto claro.
    }
  }

  @override
  Future<void> removePersistedSession() async {
    try {
      await _secretos.borrar(clave);
    } catch (_) {
      // Mejor esfuerzo.
    }
  }
}

/// El código de verificación PKCE solo se usa en flujos con navegador, que
/// esta app no tiene. En memoria: que SharedPreferences no guarde nada de
/// Supabase.
class _PkceEnMemoria extends sb.GotrueAsyncStorage {
  final _datos = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _datos[key];
  @override
  Future<void> setItem({required String key, required String value}) async =>
      _datos[key] = value;
  @override
  Future<void> removeItem({required String key}) async => _datos.remove(key);
}

class PasarelaSupabaseReal implements PasarelaSupabase {
  final AlmacenSesionSupabase _almacen;
  PasarelaSupabaseReal(this._almacen);

  sb.SupabaseClient get _c {
    try {
      return sb.Supabase.instance.client;
    } catch (_) {
      throw const ErrorAcceso(MotivoAcceso.noDisponible, 'sin inicializar');
    }
  }

  static TokenSupabase _token(sb.Session s) => TokenSupabase(
    accessToken: s.accessToken,
    venceEpoca: s.expiresAt ?? 0,
    correo: s.user.email,
  );

  static bool _esRed(Object e) =>
      e is SocketException ||
      e is TimeoutException ||
      e is http.ClientException ||
      e is sb.AuthRetryableFetchException;

  @override
  Future<TokenSupabase> entrar(
    String correo,
    String contrasena, {
    required bool persistir,
  }) async {
    final cliente = _c;
    try {
      _almacen.persistir = persistir;
      final r = await cliente.auth.signInWithPassword(
        email: correo,
        password: contrasena,
      );
      final s = r.session;
      if (s == null) {
        throw const ErrorAcceso(MotivoAcceso.desconocido, 'sin sesion');
      }
      return _token(s);
    } on ErrorAcceso {
      rethrow;
    } on sb.AuthApiException catch (e) {
      final codigo = int.tryParse(e.statusCode ?? '');
      if (codigo == 429 || e.code == 'over_request_rate_limit') {
        throw const ErrorAcceso(MotivoAcceso.limite, 'limite de intentos');
      }
      if (codigo != null && codigo >= 500) {
        throw const ErrorAcceso(MotivoAcceso.sinRespuesta, 'error 5xx');
      }
      throw ErrorAcceso(MotivoAcceso.credenciales, e.code ?? 'rechazado');
    } catch (e) {
      if (_esRed(e)) {
        throw const ErrorAcceso(MotivoAcceso.sinRespuesta, 'sin respuesta');
      }
      throw ErrorAcceso(MotivoAcceso.desconocido, e.runtimeType.toString());
    }
  }

  @override
  Future<TokenSupabase?> restaurar() async {
    final cliente = _c;
    var s = cliente.auth.currentSession;
    if (s == null) return null;
    if (s.isExpired) {
      try {
        s = (await cliente.auth.refreshSession()).session;
      } on sb.AuthApiException {
        // El token de renovación ya no vale: la sesión está perdida.
        await salir();
        return null;
      } catch (e) {
        if (_esRed(e)) {
          // Sin red no se sabe; se devuelve lo que hay y el resto lo dirá
          // `mi_sesion`.
          return _token(cliente.auth.currentSession!);
        }
        rethrow;
      }
    }
    return s == null ? null : _token(s);
  }

  @override
  Future<TokenSupabase?> renovar() async {
    try {
      final s = (await _c.auth.refreshSession()).session;
      return s == null ? null : _token(s);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Object?> miSesion() async {
    final cliente = _c;
    for (var intento = 0; ; intento++) {
      try {
        return await cliente.rpc('mi_sesion');
      } on sb.PostgrestException catch (e) {
        final caducado =
            e.code == 'PGRST301' ||
            e.code == '401' ||
            e.message.toLowerCase().contains('jwt');
        if (caducado && intento == 0) {
          // El access token venció entre dos peticiones: se renueva una vez.
          try {
            await cliente.auth.refreshSession();
            continue;
          } catch (r) {
            if (_esRed(r)) {
              throw const ErrorAcceso(MotivoAcceso.sinRespuesta, 'renovar');
            }
            throw const ErrorAcceso(MotivoAcceso.sesionCaducada, 'renovar');
          }
        }
        if (caducado) {
          throw const ErrorAcceso(MotivoAcceso.sesionCaducada, 'jwt');
        }
        final codigo = int.tryParse(e.code ?? '');
        if (codigo != null && codigo >= 500) {
          throw const ErrorAcceso(MotivoAcceso.sinRespuesta, 'rpc 5xx');
        }
        throw ErrorAcceso(MotivoAcceso.desconocido, e.code ?? 'rpc');
      } on ErrorAcceso {
        rethrow;
      } catch (e) {
        if (_esRed(e)) {
          throw const ErrorAcceso(MotivoAcceso.sinRespuesta, 'rpc sin red');
        }
        throw ErrorAcceso(MotivoAcceso.desconocido, e.runtimeType.toString());
      }
    }
  }

  @override
  Future<void> salir() async {
    try {
      // Local: cierra ESTE teléfono. El valor por omisión (global) cerraría
      // también la sesión del administrador en cualquier otro dispositivo.
      await _c.auth.signOut(scope: sb.SignOutScope.local);
    } catch (_) {
      // Sin red el SDK puede no completar el cierre en el servidor; lo local
      // se borra igual abajo.
    }
    await _almacen.removePersistedSession();
  }

  @override
  Stream<EventoSesion> get eventos {
    try {
      return _c.auth.onAuthStateChange
          .where(
            (e) =>
                e.event == sb.AuthChangeEvent.tokenRefreshed ||
                e.event == sb.AuthChangeEvent.signedOut,
          )
          .map(
            (e) => e.event == sb.AuthChangeEvent.signedOut
                ? const EventoSesion(TipoEventoSesion.cerrada)
                : EventoSesion(
                    TipoEventoSesion.renovada,
                    e.session?.accessToken,
                  ),
          );
    } on ErrorAcceso {
      return const Stream.empty();
    }
  }
}

/// Inicializa Supabase. Si falla, la app sigue funcionando para maestro y
/// alumno (login de Guacamole) y el administrador ve que su acceso no está
/// disponible, en lugar de quedarse en un spinner.
Future<void> inicializarAcceso() async {
  try {
    final almacen = AlmacenSesionSupabase(AlmacenSeguro());
    await sb.Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseClave,
      authOptions: sb.FlutterAuthClientOptions(
        localStorage: almacen,
        pkceAsyncStorage: _PkceEnMemoria(),
        detectSessionInUri: false,
      ),
    );
    final servicio = ServicioAcceso(PasarelaSupabaseReal(almacen));
    servicioAcceso = servicio;
    proveedorSesion = servicio;
  } catch (e) {
    // Solo en depuración. `debugPrint` también escribe en una compilación de
    // producción, y ahí el registro del teléfono queda al alcance de cualquier
    // aplicación que lea logcat. El tipo de la excepción no es un secreto, pero
    // la regla del proyecto es que la versión que se entrega no escribe nada.
    if (kDebugMode) {
      debugPrint('AR: Supabase no se pudo iniciar (${e.runtimeType}).');
    }
  }
}
