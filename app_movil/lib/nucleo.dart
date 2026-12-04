// ============================================================================
// Nucleo compartido: colores, cliente de la API y ajustes persistentes.
//
// Vive fuera de main.dart para que las pantallas de bloqueo y de escritorio
// remoto puedan usarlo sin que se formen importaciones circulares. main.dart
// lo reexporta, asi que desde fuera la app se sigue viendo como un solo modulo.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------- colores

class C {
  static const brand = Color(0xFF007DA0);
  static const brandSoft = Color(0xFFDCF5FD);
  static const ok = Color(0xFF468049);
  static const okSoft = Color(0xFFE5F6E5);
  static const warn = Color(0xFF9F602E);
  static const warnSoft = Color(0xFFFFECDF);
  static const crit = Color(0xFFD03F45);
  static const critSoft = Color(0xFFFFE9E7);
  // Texto e iconos que van SOBRE un fondo *Soft (los `--*-on` del prototipo).
  static const okOn = Color(0xFF417B44);
  static const warnOn = Color(0xFF9C5E2B);
  static const critOn = Color(0xFFA45552);
  static const brandOn = Color(0xFF007894);

  static const bg = Color(0xFFE9EEEF);
  static const surface = Color(0xFFF7FBFC);
  static const surface2 = Color(0xFFEFF3F5);
  static const line = Color(0xFFDDE4E6);
  static const text = Color(0xFF182022);
  static const text2 = Color(0xFF545D5F);
  static const text3 = Color(0xFF697275);
  static const textFondo = Color(0xFF636B6E);
  static const enlace = Color(0xFF00748F);
  static const sobreBrand = Colors.white;
  static const sobreCrit = Colors.white;

  // Modo oscuro
  static const dBrand = Color(0xFF00B4D8);
  static const dBrandSoft = Color(0xFF253439);
  static const dOk = Color(0xFF8ABD8B);
  static const dOkSoft = Color(0xFF2B352B);
  static const dWarn = Color(0xFFDA9F76);
  static const dWarnSoft = Color(0xFF3B2F27);
  static const dCrit = Color(0xFFFF6B6B);
  static const dCritSoft = Color(0xFF3C2D2C);
  static const dOkOn = Color(0xFF8ABD8B);
  static const dWarnOn = Color(0xFFDA9F76);
  static const dCritOn = Color(0xFFE19793);
  static const dBrandOn = Color(0xFF66BCD5);
  static const dBg = Color(0xFF0A0F11);
  static const dSurface = Color(0xFF171D1F);
  static const dSurface2 = Color(0xFF242B2E);
  static const dLine = Color(0xFF303739);
  static const dText = Color(0xFFE7EEF0);
  static const dText2 = Color(0xFFB5BCBE);
  static const dText3 = Color(0xFF99A0A2);
  static const dEnlace = Color(0xFF66BCD5);
  static const dSobreBrand = Color(0xFF06252D);
  static const dSobreCrit = Color(0xFF30100F);
}

/// Los colores de estado viven aqui y no sueltos por los widgets: un color
/// significa lo mismo en toda la app y en los dos temas.
@immutable
class Tono extends ThemeExtension<Tono> {
  final Color brand, brandSoft, ok, okSoft, warn, warnSoft, crit, critSoft;
  final Color surface2, line, text2, text3;

  /// Tinta del elemento activo (filtro, sección): casi negra en claro y casi
  /// blanca en oscuro, y el color del texto que va sobre ella.
  final Color ink, sobreInk;

  /// Texto e iconos que van encima de un fondo suave (`okSoft`, `warnSoft`,
  /// `critSoft`, `brandSoft`). El color fuerte (`ok`, `crit`...) es para
  /// puntos, arcos y barras; sobre el fondo suave no llega al contraste.
  final Color okOn, warnOn, critOn, brandOn;

  const Tono({
    required this.brand,
    required this.brandSoft,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.crit,
    required this.critSoft,
    required this.surface2,
    required this.line,
    required this.text2,
    required this.text3,
    required this.ink,
    required this.sobreInk,
    required this.okOn,
    required this.warnOn,
    required this.critOn,
    required this.brandOn,
  });

  static const claro = Tono(
    brand: C.brand,
    brandSoft: C.brandSoft,
    ok: C.ok,
    okSoft: C.okSoft,
    warn: C.warn,
    warnSoft: C.warnSoft,
    crit: C.crit,
    critSoft: C.critSoft,
    surface2: C.surface2,
    line: C.line,
    text2: C.text2,
    text3: C.text3,
    ink: C.text,
    sobreInk: C.surface,
    okOn: C.okOn,
    warnOn: C.warnOn,
    critOn: C.critOn,
    brandOn: C.brandOn,
  );

  static const oscuro = Tono(
    brand: C.dBrand,
    brandSoft: C.dBrandSoft,
    ok: C.dOk,
    okSoft: C.dOkSoft,
    warn: C.dWarn,
    warnSoft: C.dWarnSoft,
    crit: C.dCrit,
    critSoft: C.dCritSoft,
    surface2: C.dSurface2,
    line: C.dLine,
    text2: C.dText2,
    text3: C.dText3,
    ink: C.dText,
    sobreInk: C.dBg,
    okOn: C.dOkOn,
    warnOn: C.dWarnOn,
    critOn: C.dCritOn,
    brandOn: C.dBrandOn,
  );

  Color porClave(String k) => k == 'ok'
      ? ok
      : k == 'warn'
      ? warn
      : k == 'crit'
      ? crit
      : k == 'live'
      ? brand
      : text3;

  /// Color del texto que va sobre `suaveporClave(k)`. Sin tono conocido,
  /// gris `text2` como la pastilla neutra del prototipo.
  Color sobreSuaveporClave(String k) => k == 'ok'
      ? okOn
      : k == 'warn'
      ? warnOn
      : k == 'crit'
      ? critOn
      : k == 'live'
      ? brandOn
      : text2;
  Color suaveporClave(String k) => k == 'ok'
      ? okSoft
      : k == 'warn'
      ? warnSoft
      : k == 'crit'
      ? critSoft
      : k == 'live'
      ? brandSoft
      : surface2;

  @override
  Tono copyWith() => this;
  @override
  Tono lerp(ThemeExtension<Tono>? other, double t) => other as Tono? ?? this;
}

// ---------------------------------------------------------------- API

class ApiError implements Exception {
  final String mensaje;
  final String? pista;
  final int? codigo;

  /// La petición no llegó a recibir respuesta (sin red, tiempo agotado, cierre
  /// de la conexión). Una contraseña incorrecta SÍ recibe respuesta (401), así
  /// que nunca es esto.
  final bool sinRespuesta;

  /// Causa estable que el servidor (o el acceso) declara, para no deducirla del
  /// texto: `supabase_no_responde`, `sin_internet`... Nulo si no dijo ninguna.
  final String? motivo;
  ApiError(this.mensaje, [this.pista, this.codigo, this.sinRespuesta = false])
    : motivo = null;
  ApiError.conMotivo(this.mensaje, this.pista, this.codigo, this.motivo)
    : sinRespuesta = false;
  bool get requiereNuevaSesion => codigo == 401;

  /// 403: la identidad es válida pero ya no tiene ese permiso.
  bool get sinPermiso => codigo == 403;

  /// Supabase, que es quien dice si una cuenta puede actuar, no contestó. Es
  /// un fallo del servicio de cuentas, no de la API ni de la máquina.
  bool get supabaseCaido => motivo == 'supabase_no_responde';

  /// El servidor no contesta: no hubo respuesta, o contestó la puerta de
  /// entrada (502/503/504) porque lo de detrás no está. No dice POR QUÉ: puede
  /// ser que esté apagado o que falle la red. Un 503 que declara que el caído
  /// es Supabase NO es esto: la API sí está viva.
  bool get servidorNoResponde =>
      !supabaseCaido &&
      (sinRespuesta || codigo == 502 || codigo == 503 || codigo == 504);
  @override
  String toString() => mensaje;
}

class SesionUsuario {
  final String token, usuario, rol;
  final int venceEn;

  /// De dónde viene la identidad: `supabase` (la única que da rol admin) o
  /// `guacamole` (maestro y alumno, por el login de la API).
  final String origen;

  /// Claves de permiso vigentes (solo en sesiones de Supabase). Nulo = no se
  /// pudo comprobar ahora; se conservan los últimos conocidos.
  final List<String>? permisos;

  const SesionUsuario({
    required this.token,
    required this.usuario,
    required this.rol,
    required this.venceEn,
    this.origen = 'guacamole',
    this.permisos,
  });

  factory SesionUsuario.desdeJson(Map<String, dynamic> json) => SesionUsuario(
    token: json['token'] is String ? json['token'] as String : '',
    usuario: json['usuario'] is String ? json['usuario'] as String : '',
    rol: json['rol'] is String ? json['rol'] as String : 'alumno',
    venceEn: (json['vence_en'] as num?)?.toInt() ?? 0,
  );
}

/// Qué pasó al restaurar o revisar una sesión de Supabase.
class ResultadoSesion {
  /// La sesión vigente. Nula si no hay o si se cerró.
  final SesionUsuario? sesion;

  /// Por qué se cerró (texto para Acceso). Nulo si no se cerró.
  final String? aviso;

  /// No se pudo comprobar (Supabase o la red no contestaron): la sesión local
  /// sigue, con los últimos permisos conocidos.
  final bool sinComprobar;
  const ResultadoSesion({this.sesion, this.aviso, this.sinComprobar = false});
  static const ninguna = ResultadoSesion();
}

/// Cambios de la sesión de Supabase que ocurren sin que el usuario haga nada.
enum TipoEventoSesion { renovada, cerrada }

class EventoSesion {
  final TipoEventoSesion tipo;
  final String? token;
  const EventoSesion(this.tipo, [this.token]);
}

/// Lo único que [Ajustes] necesita del acceso con Supabase. Está aquí, y no en
/// `acceso_supabase.dart`, para que el núcleo no dependa del SDK ni de pruebas
/// que no lo necesitan. Si es nulo (pruebas, vista previa) no hay Supabase.
abstract class ProveedorSesion {
  /// Recupera la sesión guardada y la comprueba contra `mi_sesion`.
  Future<ResultadoSesion> restaurar();

  /// Vuelve a leer el perfil y los permisos de ahora (tras un 403).
  Future<ResultadoSesion> revisar();

  /// Pide un access token nuevo. Nulo si no se pudo.
  Future<String?> renovar();

  /// Cierra la sesión de Supabase en este teléfono. Nunca lanza.
  Future<void> salir();

  /// Renovaciones y cierres automáticos.
  Stream<EventoSesion> get eventos;
}

/// Se asigna en `main()` cuando Supabase está inicializado.
ProveedorSesion? proveedorSesion;

class EstadoServidorLambda {
  final String estado;
  final String? mensaje;
  final int? listoEnSeg;

  const EstadoServidorLambda({
    required this.estado,
    this.mensaje,
    this.listoEnSeg,
  });

  factory EstadoServidorLambda.desdeJson(Map<String, dynamic> json) =>
      EstadoServidorLambda(
        estado: json['estado'] is String ? json['estado'] as String : 'unknown',
        mensaje: json['mensaje'] is String ? json['mensaje'] as String : null,
        listoEnSeg: (json['listo_en_seg'] as num?)?.toInt(),
      );
}

/// Datos que hacen falta para abrir el escritorio de una conexion.
class AccesoEscritorio {
  /// URL del portal de Guacamole con la sesion ya iniciada.
  final String url;

  /// Segundos que la API garantiza que esa sesion sigue siendo valida.
  final int venceEn;

  final String conexion;

  AccesoEscritorio({
    required this.url,
    required this.venceEn,
    required this.conexion,
  });
}

/// Espera, con el teléfono guardado, a que el laboratorio esté disponible tras
/// pulsar Encender, y avisa con una notificación. La espera la hace un servicio
/// en primer plano de Android (`VigiaLaboratorioService.kt`); esta clase solo
/// le da la orden y los datos.
///
/// Por qué un servicio en primer plano y no un `Timer` ni `WorkManager`:
/// - Un `Timer` de Dart se queda dormido cuando Android manda la app al fondo
///   y la pantalla se apaga: justo el caso de guardar el teléfono en el bolsillo.
/// - `WorkManager` no promete puntualidad (el trabajo periódico tiene un mínimo
///   de 15 minutos y una cadena de tareas únicas queda a merced de Doze y de
///   los límites de cada fabricante) y es una dependencia nueva. Aquí el usuario
///   acaba de pedir algo y espera: es lo que un servicio en primer plano está
///   hecho para hacer, y además se ve (notificación "Encendiendo…").
///
/// "Disponible" NO es que la Lambda diga `running`: eso solo significa que la
/// máquina se encendió, y Docker, Guacamole, la base de datos y los escritorios
/// arrancan después. Tampoco basta `/salud`, que solo prueba que el proceso de
/// la API existe (y no pide token). El criterio es `/api/v1/estado` con 200
/// (la API vive y el token vale) y, además, que cada servicio de
/// [clavesNecesarias] esté en `ok` y que ninguno de la lista esté en otro
/// estado. Es lo que hace falta para que un alumno entre: puerta (proxy),
/// portal, traductor, base de datos y al menos los escritorios declarados.
/// No se usa el `estado` global porque también baja a "atención" por CPU o
/// memoria altas, que no impiden entrar.
class VigiaLaboratorio {
  /// Un arranque no se vigila para siempre: pasado este plazo se avisa de que
  /// tarda más de lo normal y se deja de comprobar. Lo normal son 1-2 minutos.
  static const plazoPredeterminado = Duration(minutes: 10);

  /// Entre comprobaciones. Cada una es una petición pequeña; 15 s da el aviso
  /// con pocos segundos de retraso y son unas 40 peticiones en el peor caso.
  static const intervaloPredeterminado = Duration(seconds: 15);

  /// Servicios (claves de `/api/v1/estado`) que tienen que estar en `ok`.
  static const clavesNecesarias = [
    'ec2',
    'guacamole_web',
    'guacd',
    'guacamole_db',
    'vnc',
  ];

  static const _canal = MethodChannel('mx.uteq.aula_remota/vigilancia');

  final Duration plazo;
  final Duration intervalo;
  const VigiaLaboratorio({
    this.plazo = plazoPredeterminado,
    this.intervalo = intervaloPredeterminado,
  });

  bool get _disponible =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Pide el permiso de notificaciones (Android 13+) y dice si hay permiso.
  /// Se llama al pulsar Encender, cuando se entiende para qué es.
  Future<bool> pedirPermiso() async {
    if (!_disponible) return false;
    try {
      return await _canal.invokeMethod<bool>('permiso') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Arranca la espera. Devuelve `false` si Android no dejó iniciarla.
  Future<bool> vigilar({required Uri estado, required String token}) async {
    if (!_disponible) return false;
    try {
      return await _canal.invokeMethod<bool>('vigilar', {
            'url': estado.toString(),
            'token': token,
            'claves': clavesNecesarias,
            'plazo_seg': plazo.inSeconds,
            'intervalo_seg': intervalo.inSeconds,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Detiene la espera y quita sus notificaciones al cerrar o caducar la sesión.
  Future<void> cancelar() async {
    if (!_disponible) return;
    try {
      await _canal.invokeMethod<void>('cancelar');
    } on PlatformException {
      // Nada que cancelar.
    } on MissingPluginException {
      // Nada que cancelar.
    }
  }
}

class Api {
  static final http.Client _compartido = http.Client();
  final String base;
  final String token;
  final http.Client _cliente;

  /// Si se da, manda sobre [token]: el access token de Supabase se renueva solo
  /// y una instancia de Api que vive minutos no puede quedarse con el viejo.
  final String Function()? tokenActual;

  /// Pide un token nuevo tras un 401. Si devuelve uno distinto, la petición se
  /// repite una sola vez. Nulo en sesiones que no se renuevan.
  final Future<String?> Function()? renovar;

  Api(
    this.base,
    this.token, {
    http.Client? cliente,
    this.tokenActual,
    this.renovar,
  }) : _cliente = cliente ?? _compartido;

  /// La Api de la sesión que hay ahora: lee el token en cada petición y, si la
  /// sesión es de Supabase, sabe renovarlo.
  factory Api.sesion({http.Client? cliente}) => Api(
    ajustes.servidor,
    ajustes.token,
    cliente: cliente,
    tokenActual: () => ajustes.token,
    renovar: ajustes.esSupabase ? ajustes.renovarToken : null,
  );

  String get _tokenVigente => tokenActual?.call() ?? token;

  Map<String, String> _cabeceras(String t) => {'Authorization': 'Bearer $t'};

  Future<Map<String, dynamic>> estado() async =>
      _comoMapa(await _pedir('/api/v1/estado'));

  /// Dirección completa de `/api/v1/estado`, la misma que usa [estado]. La
  /// vigilancia nativa del encendido consulta esa ruta por su cuenta y le lleva
  /// el token, así que exige HTTPS igual que el resto: con una URL http lanza
  /// [ApiError] en vez de dejar que el token salga en claro.
  Uri get urlEstado {
    final destino = _uri('/api/v1/estado');
    _validarTransporte(destino);
    return destino;
  }

  /// `as Map` fuera del try de `_pedir` lanzaba un TypeError (no un ApiError)
  /// si un proxy o una API rota devolvía una lista o `null` con un 200: la
  /// pantalla solo atrapa ApiError y se quedaba con el indicador de carga.
  static Map<String, dynamic> _comoMapa(dynamic json) {
    if (json is Map<String, dynamic>) return json;
    throw ApiError(
      'El servidor respondió algo inesperado',
      'Inténtalo de nuevo en un momento.',
    );
  }

  /// ¿Contesta la API? Usa `/salud`, que no pide token: sirve para saber si el
  /// servidor ya volvió antes de tener una sesión. No dice que Guacamole o los
  /// escritorios estén listos; eso solo lo sabe `/estado`, que sí pide sesión.
  Future<bool> responde() async {
    try {
      await _pedir('/api/v1/salud', autenticar: false, segundos: 8);
      return true;
    } on ApiError {
      return false;
    }
  }

  Future<SesionUsuario> iniciarSesion(String usuario, String contrasena) async {
    final json = await _pedir(
      '/api/v1/sesion',
      metodo: 'POST',
      autenticar: false,
      cuerpo: {'usuario': usuario, 'contrasena': contrasena},
    );
    final sesion = SesionUsuario.desdeJson(json as Map<String, dynamic>);
    if (sesion.token.isEmpty ||
        sesion.usuario.isEmpty ||
        !const {'admin', 'maestro', 'alumno'}.contains(sesion.rol) ||
        sesion.venceEn <= 0) {
      throw ApiError(
        'La respuesta de sesión no es válida',
        'El servidor no devolvió una identidad completa.',
      );
    }
    // El login de Guacamole nunca da administrador: el rol admin solo lo da
    // Supabase. Un servidor anterior que aún lo devolviera no engaña a la app.
    if (sesion.rol == 'admin') {
      return SesionUsuario(
        token: sesion.token,
        usuario: sesion.usuario,
        rol: 'maestro',
        venceEn: sesion.venceEn,
      );
    }
    return sesion;
  }

  Future<Map<String, dynamic>> actividad({
    String tipo = 'todo',
    int limite = 50,
    String? desde,
  }) async {
    final q = <String, String>{'tipo': tipo, 'limite': '$limite'};
    if (desde != null && desde.isNotEmpty) q['desde'] = desde;
    return _comoMapa(await _pedir(_ruta('/api/v1/actividad', q)));
  }

  /// Historial de avisos (`estado`: todas, pendientes, abierta, reconocida o
  /// resuelta). Un servidor anterior no tiene esta ruta y responde 404.
  Future<Map<String, dynamic>> avisos({
    String estado = 'resuelta',
    int limite = 50,
  }) async => _comoMapa(
    await _pedir(
      _ruta('/api/v1/avisos', {'estado': estado, 'limite': '$limite'}),
    ),
  );

  /// Marca un aviso pendiente como reconocido. Solo admin o maestro.
  Future<void> reconocerAviso({
    required String actor,
    required String id,
  }) async {
    await _pedir(
      _ruta('/api/v1/avisos/reconocer', {'quien': actor, 'id': id}),
      metodo: 'POST',
    );
  }

  Future<void> congelar({required String actor, required String usuario}) =>
      _accion('congelar', actor: actor, usuario: usuario);

  Future<void> descongelar({required String actor, required String usuario}) =>
      _accion('descongelar', actor: actor, usuario: usuario);

  /// Corta la conexión y bloquea la cuenta. Devuelve el cuerpo porque un
  /// fallo parcial llega con 200: la cuenta quedó bloqueada pero la sesión
  /// no se pudo cerrar, y el campo `aviso` lo dice.
  Future<Map<String, dynamic>> expulsar({
    required String actor,
    required String usuario,
    String? motivo,
  }) => _accion('expulsar', actor: actor, usuario: usuario, motivo: motivo);

  /// Deshace el bloqueo de Retirar. El usuario va en la cadena de consulta y
  /// la petición no lleva cuerpo, igual que expulsar y congelar.
  Future<Map<String, dynamic>> readmitir({
    required String actor,
    required String usuario,
  }) => _accion('readmitir', actor: actor, usuario: usuario);

  Future<Map<String, dynamic>> _accion(
    String accion, {
    required String actor,
    required String usuario,
    String? motivo,
  }) async {
    final q = <String, String>{'quien': actor, 'usuario': usuario};
    if (motivo != null && motivo.trim().isNotEmpty) q['motivo'] = motivo.trim();
    final json = await _pedir(_ruta('/api/v1/$accion', q), metodo: 'POST');
    // La acción ya se hizo si llegó un 2xx: un cuerpo que no es un objeto
    // no debe convertirse en error, solo se queda sin campos que leer.
    return json is Map<String, dynamic> ? json : const <String, dynamic>{};
  }

  /// Pide a la API una sesion de Guacamole para esa conexion.
  ///
  /// La contrasena de Guacamole nunca llega al telefono: la API se autentica
  /// por su cuenta y devuelve la URL ya firmada. Si el APK se descompila, ahi
  /// no hay credenciales del laboratorio que sacar.
  Future<AccesoEscritorio> escritorio(String conexion, {String? quien}) async {
    final q = <String, String>{'conexion': conexion};
    if (quien != null && quien.isNotEmpty) q['quien'] = quien;
    final d = _comoMapa(
      await _pedir(_ruta('/api/v1/escritorio', q), segundos: 20),
    );
    final url = d['url'];
    if (url is! String || url.trim().isEmpty) {
      throw ApiError(
        'No se pudo abrir el escritorio',
        'El servidor no devolvió una URL válida.',
      );
    }
    final destino = Uri.tryParse(url);
    if (destino == null) {
      throw ApiError(
        'No se pudo abrir el escritorio',
        'El servidor devolvió una URL mal formada.',
      );
    }
    try {
      _validarTransporte(destino);
    } on ApiError catch (error) {
      throw ApiError('No se pudo abrir el escritorio', error.mensaje);
    }
    return AccesoEscritorio(
      url: url,
      venceEn: d['vence_en'] is num ? (d['vence_en'] as num).toInt() : 1800,
      conexion: d['conexion'] is String ? d['conexion'] as String : conexion,
    );
  }

  /// Habla con la Lambda de control (`estado`, `encender`, `apagar`...). Se
  /// identifica con el access token de Supabase, igual que la API; la Lambda
  /// consulta el permiso de cada acción. Ya no hay token propio de la Lambda.
  Future<EstadoServidorLambda> controlarServidor({
    required String url,
    required String accion,
  }) async {
    try {
      final destino = Uri.parse(url);
      _validarTransporte(destino);
      var enviado = _tokenVigente;
      var respuesta = await _enviarLambda(destino, accion, enviado);
      if (respuesta.statusCode == 401 && renovar != null) {
        final nuevo = await renovar!();
        if (nuevo != null && nuevo.isNotEmpty && nuevo != enviado) {
          enviado = nuevo;
          respuesta = await _enviarLambda(destino, accion, enviado);
        }
      }
      final json = _decodificar(respuesta);
      if (respuesta.statusCode < 200 || respuesta.statusCode >= 300) {
        throw _errorHttp(respuesta.statusCode, json);
      }
      final estado = EstadoServidorLambda.desdeJson(
        json as Map<String, dynamic>,
      );
      if (estado.estado == 'unknown') {
        throw ApiError(
          'La respuesta del control no es válida',
          'Revisa que la Function URL sea la del control del servidor.',
        );
      }
      return estado;
    } on TimeoutException {
      throw ApiError(
        'El control del servidor no respondió a tiempo',
        'Inténtalo de nuevo en un momento.',
        null,
        true,
      );
    } catch (e) {
      if (e is ApiError) rethrow;
      throw ApiError(
        'No se pudo contactar el control del servidor',
        'Comprueba la conexión y la Function URL configurada.',
        null,
        true,
      );
    }
  }

  Future<http.Response> _enviarLambda(Uri destino, String accion, String t) =>
      _cliente
          .post(
            destino,
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              ..._cabeceras(t),
            },
            body: jsonEncode({'accion': accion}),
          )
          .timeout(const Duration(seconds: 20));

  /// ¿Hay internet en el teléfono? Cualquier respuesta HTTP, aunque sea un
  /// error, prueba que sí: lo que no existe es "no hubo ninguna respuesta de
  /// ninguno". Sirve para no culpar al servidor de lo que es del teléfono.
  Future<bool> hayInternet(Iterable<Uri> sondas) async {
    final intentos = sondas.map((u) async {
      try {
        _validarTransporte(u);
        await _cliente.get(u).timeout(const Duration(seconds: 5));
        return true;
      } catch (_) {
        return false;
      }
    });
    final resultados = await Future.wait(intentos);
    return resultados.any((r) => r);
  }

  /// `/salud` de esta API, sin token, como sonda de red.
  Uri get urlSalud => _uri('/api/v1/salud');

  Future<dynamic> _pedir(
    String ruta, {
    String metodo = 'GET',
    bool autenticar = true,
    Map<String, dynamic>? cuerpo,
    int segundos = 12,
    bool renovado = false,
  }) async {
    try {
      final uri = _uri(ruta);
      _validarTransporte(uri);
      final headers = <String, String>{};
      final enviado = _tokenVigente;
      if (autenticar && enviado.isNotEmpty) headers.addAll(_cabeceras(enviado));
      http.Response respuesta;
      if (metodo == 'POST') {
        if (cuerpo != null) {
          headers['Content-Type'] = 'application/json; charset=utf-8';
        }
        respuesta = await _cliente
            .post(
              uri,
              headers: headers,
              body: cuerpo == null ? null : jsonEncode(cuerpo),
            )
            .timeout(Duration(seconds: segundos));
      } else {
        respuesta = await _cliente
            .get(uri, headers: headers)
            .timeout(Duration(seconds: segundos));
      }
      // Un 401 con sesión de Supabase suele ser solo un access token vencido:
      // se pide uno nuevo y se repite UNA vez. Si tampoco sirve, es sesión
      // caducada de verdad.
      if (respuesta.statusCode == 401 &&
          autenticar &&
          !renovado &&
          renovar != null) {
        final nuevo = await renovar!();
        if (nuevo != null && nuevo.isNotEmpty && nuevo != enviado) {
          return _pedir(
            ruta,
            metodo: metodo,
            autenticar: autenticar,
            cuerpo: cuerpo,
            segundos: segundos,
            renovado: true,
          );
        }
      }
      final json = _decodificar(respuesta);
      if (respuesta.statusCode < 200 || respuesta.statusCode >= 300) {
        throw _errorHttp(respuesta.statusCode, json);
      }
      return json;
    } on TimeoutException {
      throw ApiError(
        'El servidor no respondió a tiempo',
        'Puede estar apagado o iniciando. Inténtalo de nuevo.',
        null,
        true,
      );
    } on FormatException {
      throw ApiError(
        'El servidor respondió algo inesperado',
        'Inténtalo de nuevo en un momento.',
      );
    } catch (e) {
      if (e is ApiError) rethrow;
      throw ApiError(
        'No se pudo conectar',
        'Comprueba la dirección del servidor y tu conexión.',
        null,
        true,
      );
    }
  }

  Uri _uri(String ruta) {
    var texto = base.trim();
    if (!texto.contains('://')) texto = 'https://$texto';
    final origen = Uri.parse(texto);
    var basePath = origen.path.replaceFirst(RegExp(r'/+$'), '');
    final relativa = Uri.parse(ruta.startsWith('/') ? ruta : '/$ruta');
    var rutaPath = relativa.path;
    if (basePath.endsWith('/api') && rutaPath.startsWith('/api/')) {
      rutaPath = rutaPath.substring(4);
    }
    return origen.replace(
      path: '$basePath$rutaPath',
      queryParameters: relativa.hasQuery ? relativa.queryParameters : null,
    );
  }

  static void _validarTransporte(Uri uri) {
    final hostValido = RegExp(r'^[A-Za-z0-9.:-]+$').hasMatch(uri.host);
    if (uri.host.isEmpty || !hostValido) {
      throw ApiError(
        'La dirección del servidor no es válida',
        'Revísala y vuelve a intentarlo.',
      );
    }
    final loopback =
        uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1';
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) {
      throw ApiError(
        'La conexión no es segura',
        'Usa una dirección HTTPS para no exponer credenciales ni tokens.',
      );
    }
  }

  static String _ruta(String path, Map<String, String> query) =>
      Uri(path: path, queryParameters: query).toString();

  /// JSON es UTF-8 por definicion (RFC 8259), asi que se prueba eso primero.
  ///
  /// Pero package:http decide la codificacion por el charset de la cabecera, y
  /// cuando no hay charset usa latin-1: los bytes de una "á" llegan entonces
  /// como dos caracteres sueltos y utf8.decode revienta. Nuestra API siempre
  /// manda "charset=utf-8", pero un proxy mal configurado delante puede
  /// quitarlo, y el sintoma seria "la respuesta no es JSON valido" en una
  /// peticion que de hecho fue bien. El respaldo usa el texto ya decodificado
  /// por http con lo que la cabecera dijera.
  static dynamic _decodificar(http.Response respuesta) {
    if (respuesta.bodyBytes.isEmpty) return <String, dynamic>{};
    try {
      return jsonDecode(utf8.decode(respuesta.bodyBytes));
    } on FormatException {
      return jsonDecode(respuesta.body);
    }
  }

  static ApiError _errorHttp(int codigo, dynamic cuerpo) {
    final mapa = cuerpo is Map<String, dynamic>
        ? cuerpo
        : const <String, dynamic>{};
    final String mensaje;
    if (codigo == 403) {
      // El permiso se revocó o nunca existió: se dice así, no con el texto
      // genérico de "no pudo atender".
      mensaje = 'Tu cuenta no tiene permiso para esto';
    } else {
      mensaje = mapa['error'] is String
          ? mapa['error'] as String
          : 'El servidor no pudo atender la petición';
    }
    final detalle = codigo == 403
        ? 'Pídele al administrador que revise tus permisos.'
        : mapa['detalle'] is String
        ? mapa['detalle'] as String
        : (mapa['error'] is String
              ? null
              : 'Inténtalo de nuevo en un momento.');
    final motivo = mapa['motivo'];
    if (motivo is String && motivo.isNotEmpty) {
      return ApiError.conMotivo(mensaje, detalle, codigo, motivo);
    }
    return ApiError(mensaje, detalle, codigo);
  }
}

// ---------------------------------------------------------------- ajustes

abstract class AlmacenSecretos {
  Future<String?> leer(String clave);
  Future<void> escribir(String clave, String valor);
  Future<void> borrar(String clave);
}

class AlmacenSeguro implements AlmacenSecretos {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  @override
  Future<String?> leer(String clave) => _storage.read(key: clave);

  @override
  Future<void> escribir(String clave, String valor) =>
      _storage.write(key: clave, value: valor);

  @override
  Future<void> borrar(String clave) => _storage.delete(key: clave);
}

class Ajustes extends ChangeNotifier {
  static const servidorCompilado = String.fromEnvironment('AR_SERVIDOR');

  /// Function URL de la Lambda de control. No es un secreto (la protege el JWT
  /// de Supabase, no el hecho de conocerla), así que puede ir al compilar y
  /// nadie tiene que teclearla. Vacía salvo que se pida.
  static const lambdaUrlCompilada = String.fromEnvironment('AR_LAMBDA_URL');

  /// Permisos que un maestro tiene por su rol de Guacamole. Un administrador
  /// de Supabase NO usa esta lista: usa los que dice `mi_sesion`.
  static const _permisosDocente = {
    'app.acceder',
    'infraestructura.consultar',
    'auditoria.consultar',
    'escritorios.observar',
    'sesiones.expulsar',
    'sesiones.readmitir',
    'sesiones.congelar',
    'sesiones.descongelar',
    'avisos.reconocer',
  };

  final AlmacenSecretos _secretos;
  Ajustes({AlmacenSecretos? secretos})
    : _secretos = secretos ?? AlmacenSeguro();

  String servidor = servidorCompilado;
  String token = '';
  String usuario = '';
  String rol = '';

  /// `supabase` (administrador), `guacamole` (maestro o alumno) o vacío.
  String origen = '';

  /// Claves de permiso de la sesión de Supabase. Sin secretos: solo decide qué
  /// botones se pintan; quien manda es el servidor en cada petición.
  Set<String> permisos = {};
  String lambdaUrl = lambdaUrlCompilada;
  DateTime? sesionVence;
  bool oscuro = false;
  int refrescoSeg = 10;
  bool cargado = false;
  bool bienvenidaVista = false;
  bool mantenerSesion = true;

  /// Por qué se cerró la sesión sin que el usuario lo pidiera (renovación
  /// fallida, cuenta deshabilitada). Acceso lo enseña y lo consume.
  String? avisoAcceso;
  StreamSubscription<EventoSesion>? _eventos;

  /// Avisar con una notificación cuando el laboratorio quede disponible tras
  /// pulsar Encender. Es el único aviso que existe hoy.
  bool avisoEncendido = true;

  // Bloqueo de la app
  bool bloqueoActivo = false;
  bool usarBiometrico = true;
  String _pinSal = '';
  String _pinHash = '';

  bool get tienePin => _pinHash.isNotEmpty;
  bool get esSupabase => origen == 'supabase';

  /// Quien entró con el login de Guacamole sin ser docente: solo puede mirar
  /// su propio escritorio.
  bool get soloSuEscritorio =>
      !esSupabase && rol != 'admin' && rol != 'maestro';

  /// ¿Esta sesión puede hacer [permiso]? Si no, el botón no se pinta.
  ///
  /// Con Supabase manda la lista de `mi_sesion`, sin excepciones. Con el login
  /// de Guacamole (maestro) valen los permisos académicos de su rol; nada de
  /// infraestructura, porque encender la máquina solo lo da Supabase.
  bool puede(String permiso) {
    if (esSupabase) return permisos.contains(permiso);
    if (rol == 'admin' || rol == 'maestro') {
      return _permisosDocente.contains(permiso);
    }
    return false;
  }

  Future<void> cargar() async {
    try {
      final p = await SharedPreferences.getInstance();
      servidor = p.getString('servidor') ?? servidorCompilado;
      bienvenidaVista = p.getBool('bienvenida_vista') ?? false;
      mantenerSesion = p.getBool('mantener_sesion') ?? true;
      usuario = p.getString('usuario') ?? '';
      rol = p.getString('rol') ?? '';
      origen = p.getString('origen_sesion') ?? '';
      permisos = (p.getStringList('permisos') ?? const <String>[]).toSet();
      final venceMs = p.getInt('sesion_vence_ms');
      sesionVence = venceMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(venceMs);
      final urlGuardada = p.getString('lambda_url');
      lambdaUrl = (urlGuardada == null || urlGuardada.isEmpty)
          ? lambdaUrlCompilada
          : urlGuardada;
      oscuro = p.getBool('oscuro') ?? false;
      refrescoSeg = p.getInt('refresco') ?? 10;
      avisoEncendido = p.getBool('aviso_encendido') ?? true;
      bloqueoActivo = p.getBool('bloqueo') ?? false;
      usarBiometrico = p.getBool('biometrico') ?? true;
      _pinSal = p.getString('pin_sal') ?? '';
      _pinHash = p.getString('pin_hash') ?? '';

      // Migra instalaciones anteriores: el token deja SharedPreferences y
      // pasa al almacén cifrado del sistema una sola vez.
      final tokenAnterior = p.getString('token');
      if (tokenAnterior != null && tokenAnterior.isNotEmpty) {
        try {
          await _secretos.escribir('token_sesion', tokenAnterior);
        } catch (_) {
          // Nunca conservamos la copia heredada en texto claro si el
          // keystore no está disponible.
        }
        await p.remove('token');
      }
      // El token de la Lambda se retiró: la Lambda ya valida el JWT de
      // Supabase. Si una instalación anterior lo dejó en el almacén cifrado,
      // se borra para no custodiar un secreto que ya no sirve.
      try {
        await _secretos.borrar('lambda_token');
      } catch (_) {
        // Mejor esfuerzo.
      }

      if (origen == 'supabase') {
        await _restaurarSupabase(p);
      } else {
        // Un administrador solo puede venir de Supabase. Una sesión anterior
        // guardada con rol admin por el login de Guacamole se degrada.
        if (rol == 'admin') rol = 'maestro';
        try {
          if (mantenerSesion) {
            token = await _secretos.leer('token_sesion') ?? '';
          }
        } catch (_) {
          token = '';
        }
      }

      if (token.isEmpty) {
        sesionVence = null;
        await p.remove('sesion_vence_ms');
      }
    } catch (_) {
      // Un keystore bloqueado nunca debe dejar la app en un spinner infinito
      // ni degradar secretos a SharedPreferences.
      token = '';
      sesionVence = null;
    } finally {
      cargado = true;
      notifyListeners();
    }
  }

  /// La sesión de Supabase no está en este almacén: la guarda el propio SDK en
  /// el almacén cifrado. Aquí solo se pregunta si sigue valiendo.
  Future<void> _restaurarSupabase(SharedPreferences p) async {
    token = '';
    sesionVence = null;
    final proveedor = proveedorSesion;
    if (!mantenerSesion || proveedor == null) return;
    ResultadoSesion r;
    try {
      r = await proveedor.restaurar();
    } catch (_) {
      r = ResultadoSesion.ninguna;
    }
    final s = r.sesion;
    if (s == null) {
      // Sin sesión o cerrada por el servidor: se limpia lo local y, si hay
      // motivo, Acceso lo dice.
      avisoAcceso = r.aviso;
      usuario = '';
      rol = '';
      origen = '';
      permisos = {};
      await _olvidarSesionLocal(p);
      return;
    }
    token = s.token;
    rol = 'admin';
    if (s.usuario.isNotEmpty) usuario = s.usuario;
    final nuevos = s.permisos;
    if (nuevos != null) {
      permisos = nuevos.toSet();
      await p.setStringList('permisos', nuevos);
    }
    _escuchar();
  }

  Future<void> _olvidarSesionLocal(SharedPreferences p) async {
    await p.remove('usuario');
    await p.remove('rol');
    await p.remove('origen_sesion');
    await p.remove('permisos');
    await p.remove('sesion_vence_ms');
  }

  /// Renovaciones y cierres que hace el SDK por su cuenta. Sin esto, el token
  /// de la app quedaría viejo a la hora y una sesión revocada no se notaría.
  void _escuchar() {
    _eventos?.cancel();
    final proveedor = proveedorSesion;
    if (proveedor == null) return;
    _eventos = proveedor.eventos.listen((e) async {
      if (!esSupabase || token.isEmpty) return;
      if (e.tipo == TipoEventoSesion.renovada) {
        final nuevo = e.token;
        if (nuevo != null && nuevo.isNotEmpty && nuevo != token) {
          token = nuevo;
          notifyListeners();
        }
      } else {
        avisoAcceso = 'Tu sesión caducó. Inicia sesión de nuevo.';
        await caducarSesion();
      }
    });
  }

  /// Pide un access token nuevo y lo adopta. Lo usa [Api] tras un 401.
  Future<String?> renovarToken() async {
    final nuevo = await proveedorSesion?.renovar();
    if (nuevo == null || nuevo.isEmpty) return null;
    if (nuevo != token) {
      token = nuevo;
      notifyListeners();
    }
    return nuevo;
  }

  /// Vuelve a leer los permisos de ahora. Se llama tras un 403: si la cuenta
  /// perdió `app.acceder` o se deshabilitó, se cierra con motivo; si solo
  /// perdió un permiso, los botones correspondientes dejan de pintarse.
  /// Devuelve `true` si la sesión sigue.
  Future<bool> revisarPermisos() async {
    if (!esSupabase) return true;
    final proveedor = proveedorSesion;
    if (proveedor == null) return true;
    ResultadoSesion r;
    try {
      r = await proveedor.revisar();
    } catch (_) {
      return true;
    }
    if (r.sesion == null && r.aviso != null) {
      avisoAcceso = r.aviso;
      await caducarSesion(cerrarEnSupabase: false);
      return false;
    }
    final nuevos = r.sesion?.permisos;
    if (nuevos != null) {
      permisos = nuevos.toSet();
      final p = await SharedPreferences.getInstance();
      if (mantenerSesion) await p.setStringList('permisos', nuevos);
      notifyListeners();
    }
    return true;
  }

  Future<void> marcarBienvenida() async {
    bienvenidaVista = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool('bienvenida_vista', true);
    notifyListeners();
  }

  Future<void> guardarSesion({
    required String token,
    required String usuario,
    required String rol,
    required bool mantener,
    required int venceEn,
    String origen = 'guacamole',
    List<String>? permisos,
  }) async {
    this.token = token;
    this.usuario = usuario;
    this.rol = rol;
    this.origen = origen;
    this.permisos = (permisos ?? const <String>[]).toSet();
    avisoAcceso = null;
    // El access token de Supabase se renueva solo: no hay una hora fija a la
    // que "caduque" la sesión, la vigila el SDK y avisa por [eventos].
    sesionVence = esSupabase
        ? null
        : DateTime.now().add(Duration(seconds: venceEn));
    final p = await SharedPreferences.getInstance();
    if (mantener) {
      var almacenado = false;
      if (esSupabase) {
        // El SDK ya guardó la sesión (y su token de renovación) en el almacén
        // cifrado, y solo si se pidió mantenerla. Aquí NO va ningún token.
        almacenado = true;
      } else {
        try {
          await _secretos.escribir('token_sesion', token);
          almacenado = true;
        } catch (_) {
          // La sesión actual puede continuar en memoria, pero no se promete
          // restaurarla si el almacén cifrado del sistema está bloqueado.
        }
      }
      mantenerSesion = almacenado;
      await p.setBool('mantener_sesion', almacenado);
      if (almacenado) {
        await p.setString('usuario', usuario);
        await p.setString('rol', rol);
        await p.setString('origen_sesion', origen);
        if (esSupabase) {
          await p.setStringList('permisos', this.permisos.toList()..sort());
          await p.remove('sesion_vence_ms');
        } else {
          await p.remove('permisos');
          await p.setInt(
            'sesion_vence_ms',
            sesionVence!.millisecondsSinceEpoch,
          );
        }
      } else {
        await _olvidarSesionLocal(p);
      }
    } else {
      mantenerSesion = false;
      await p.setBool('mantener_sesion', false);
      try {
        await _secretos.borrar('token_sesion');
      } catch (_) {
        // Borrado de mejor esfuerzo; el token no se copia a preferencias.
      }
      await _olvidarSesionLocal(p);
    }
    if (esSupabase) _escuchar();
    notifyListeners();
  }

  /// La sesión caducó sola (401, renovación fallida o vencimiento del plazo):
  /// se va lo que ES de la sesión (token, identidad, rol y permisos).
  ///
  /// La dirección de la Lambda se queda. No es parte de la sesión sino
  /// configuración del dispositivo, y no es un secreto: sin sesión de
  /// Supabase la Lambda no hace nada de todos modos.
  Future<void> caducarSesion({bool cerrarEnSupabase = true}) async {
    final eraSupabase = esSupabase;
    token = '';
    usuario = '';
    rol = '';
    origen = '';
    permisos = {};
    sesionVence = null;
    await _eventos?.cancel();
    _eventos = null;
    if (eraSupabase && cerrarEnSupabase) {
      try {
        await proveedorSesion?.salir();
      } catch (_) {
        // La salida local no depende de que Supabase conteste.
      }
    }
    final p = await SharedPreferences.getInstance();
    try {
      await _secretos.borrar('token_sesion');
    } catch (_) {
      // La salida local no depende de que el keystore acepte el borrado.
    }
    await _olvidarSesionLocal(p);
    notifyListeners();
  }

  /// El usuario cierra la sesión a mano desde Cuenta.
  Future<void> cerrarSesion() async {
    avisoAcceso = null;
    await caducarSesion();
  }

  /// Guarda la dirección de la Lambda. No lleva token: la Lambda valida el
  /// JWT de Supabase de la sesión.
  Future<void> guardarControlServidor({required String url}) async {
    lambdaUrl = url.trim();
    final p = await SharedPreferences.getInstance();
    await p.setString('lambda_url', lambdaUrl);
    notifyListeners();
  }

  Future<void> guardarAvisoEncendido(bool valor) async {
    final p = await SharedPreferences.getInstance();
    avisoEncendido = valor;
    await p.setBool('aviso_encendido', valor);
    notifyListeners();
  }

  Future<void> guardar({String? s, bool? o, bool? bloqueo}) async {
    final p = await SharedPreferences.getInstance();
    if (s != null) {
      servidor = s.trim();
      await p.setString('servidor', servidor);
    }
    if (o != null) {
      oscuro = o;
      await p.setBool('oscuro', o);
    }
    if (bloqueo != null) {
      bloqueoActivo = bloqueo;
      await p.setBool('bloqueo', bloqueo);
    }
    notifyListeners();
  }

  /// Guarda el PIN como SHA-256 de (sal + PIN), nunca en claro.
  ///
  /// El sal es distinto en cada telefono. Sin el, un PIN de 6 digitos son solo
  /// un millon de combinaciones: cualquiera con el fichero de preferencias
  /// tendria una tabla precalculada de todos los hashes posibles en segundos.
  /// Con sal por dispositivo esa tabla hay que rehacerla para cada telefono.
  ///
  /// Que quede claro lo que esto es y lo que no: protege frente a alguien que
  /// toma el telefono desbloqueado, no frente a un analisis forense del
  /// dispositivo. Lo que de verdad guarda el token es el cifrado de Android.
  Future<void> definirPin(String pin) async {
    final p = await SharedPreferences.getInstance();
    final azar = Random.secure();
    final sal = List<int>.generate(16, (_) => azar.nextInt(256));
    _pinSal = base64Encode(sal);
    _pinHash = _hashear(pin, _pinSal);
    await p.setString('pin_sal', _pinSal);
    await p.setString('pin_hash', _pinHash);
    notifyListeners();
  }

  bool comprobarPin(String pin) {
    if (_pinHash.isEmpty) return false;
    // Comparacion en tiempo constante: con == , el tiempo de respuesta filtra
    // cuantos caracteres del hash coinciden. Aqui casi no importa (son 6
    // digitos y hay bloqueo por intentos), pero comparar hashes asi es la
    // costumbre correcta y no cuesta nada.
    final calculado = _hashear(pin, _pinSal);
    var iguales = calculado.length == _pinHash.length ? 0 : 1;
    for (var i = 0; i < calculado.length && i < _pinHash.length; i++) {
      iguales |= calculado.codeUnitAt(i) ^ _pinHash.codeUnitAt(i);
    }
    return iguales == 0;
  }

  Future<void> quitarBloqueo() async {
    final p = await SharedPreferences.getInstance();
    _pinSal = '';
    _pinHash = '';
    bloqueoActivo = false;
    await p.remove('pin_sal');
    await p.remove('pin_hash');
    await p.setBool('bloqueo', false);
    notifyListeners();
  }

  static String _hashear(String pin, String sal) =>
      sha256.convert(utf8.encode('$sal|$pin')).toString();

  bool get configurado => servidor.isNotEmpty && token.isNotEmpty;
  bool get sesionCaducada =>
      token.isNotEmpty &&
      sesionVence != null &&
      !DateTime.now().isBefore(sesionVence!);
  bool get controlServidorConfigurado => lambdaUrl.isNotEmpty;
}

final ajustes = Ajustes();
