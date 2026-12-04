import 'dart:math' as math;

enum TonoMedidor { sinDato, ok, warn, crit }

TonoMedidor tonoPorcentaje(num? valor) {
  if (valor == null || valor < 0) return TonoMedidor.sinDato;
  if (valor >= 92) return TonoMedidor.crit;
  if (valor >= 80) return TonoMedidor.warn;
  return TonoMedidor.ok;
}

TonoMedidor tonoEscritorios(int? libres) {
  if (libres == null) return TonoMedidor.sinDato;
  if (libres <= 0) return TonoMedidor.crit;
  if (libres == 1) return TonoMedidor.warn;
  return TonoMedidor.ok;
}

class EstadoAula {
  final DateTime? generado;
  final String estado;
  final String estadoTexto;
  final String mensaje;
  final Recursos recursos;
  final List<Servicio> servicios;
  final Sesiones sesiones;
  final List<Alerta> alertas;
  final ApagadoPrevisto? apagado;

  /// La API no pudo calcular el estado entero a tiempo y lo dice
  /// (`incompleto: true`). Solo viene en ese caso; su ausencia vale `false`.
  final bool incompleto;

  /// Bloques que faltan cuando `incompleto` (`servicios`, `sesiones`...).
  final List<String> faltan;

  const EstadoAula({
    this.generado,
    this.estado = 'desconocido',
    this.estadoTexto = 'Sin datos',
    this.mensaje = 'No hay datos disponibles.',
    this.recursos = const Recursos(),
    this.servicios = const [],
    this.sesiones = const Sesiones(),
    this.alertas = const [],
    this.apagado,
    this.incompleto = false,
    this.faltan = const [],
  });

  factory EstadoAula.fromJson(Object? json) {
    final m = _mapa(json);
    final incompleto = m['incompleto'] == true;
    final faltan = m['faltan'] is List
        ? [
            for (final f in m['faltan'] as List)
              if (f is String && f.isNotEmpty) f,
          ]
        : const <String>[];
    return EstadoAula(
      incompleto: incompleto,
      faltan: faltan,
      generado: _fechaEpoch(m['generado']),
      estado: _cadena(m['estado'], 'desconocido'),
      estadoTexto: _cadena(m['estado_texto'], 'Sin datos'),
      mensaje: _cadena(m['mensaje'], 'No hay datos disponibles.'),
      recursos: Recursos.fromJson(m['recursos']),
      servicios: serviciosDesdeJson(m['servicios']),
      sesiones: Sesiones.fromJson(
        m['sesiones'],
        incompleto: incompleto,
        faltaBloque: faltan.contains('sesiones'),
      ),
      alertas: alertasDesdeJson(m['alertas']),
      apagado: ApagadoPrevisto.fromJson(m['apagado']),
    );
  }

  /// Avisos que cuentan: Atención o Crítico y todavía sin reconocer. Es la
  /// única cuenta de la app: la insignia de la barra, el botón "Ver los N
  /// avisos" y la lista "Abiertas" salen de aquí. Los informativos y el
  /// "Todo funciona bien" se muestran pero no suman.
  List<Alerta> get avisosQueCuentan =>
      alertas.where((a) => a.cuenta).toList(growable: false);

  /// Avisos solo informativos ("Queda 1 escritorio libre"): visibles en
  /// Avisos, pero sin número rojo.
  List<Alerta> get avisosInformativos =>
      alertas.where((a) => a.informativa).toList(growable: false);

  /// Aviso que destaca Inicio: primero el que cuenta; si no hay, uno ya
  /// reconocido (el laboratorio sigue con el problema aunque alguien lo
  /// sepa); si no, el informativo ("Todo funciona bien"). Un aviso resuelto
  /// nunca se destaca.
  Alerta? get avisoDestacado {
    for (final a in alertas) {
      if (a.cuenta) return a;
    }
    for (final a in alertas) {
      if (a.reconocida) return a;
    }
    for (final a in alertas) {
      if (!a.resuelta) return a;
    }
    return null;
  }
}

/// Próximo apagado automático del servidor, tal como lo calcula la API.
///
/// Solo existe cuando el apagado va a ocurrir de verdad: si el servidor no
/// manda el bloque (versión antigua de la API), si falta algún dato, o si el
/// apagado está desactivado (configuración o fichero `no-apagar`), `fromJson`
/// devuelve null y la pantalla no dibuja nada.
class ApagadoPrevisto {
  final String hora;
  final int inactividadMin;
  final int faltanSeg;

  const ApagadoPrevisto({
    required this.hora,
    required this.inactividadMin,
    required this.faltanSeg,
  });

  static ApagadoPrevisto? fromJson(Object? json) {
    final m = _mapa(json);
    final hora = _cadena(m['hora']);
    final inactividad = _entero(m['inactividad_min']);
    final faltan = _entero(m['faltan_seg']);
    if (m['activo'] != true ||
        hora.isEmpty ||
        inactividad == null ||
        inactividad <= 0 ||
        faltan == null ||
        faltan < 0) {
      return null;
    }
    return ApagadoPrevisto(
      hora: hora,
      inactividadMin: inactividad,
      faltanSeg: faltan,
    );
  }

  /// "4 h 48 min", "35 min" o "menos de 1 min".
  String get faltaTexto {
    final min = faltanSeg ~/ 60;
    if (min < 1) return 'menos de 1 min';
    if (min < 60) return '$min min';
    final resto = min % 60;
    return resto == 0 ? '${min ~/ 60} h' : '${min ~/ 60} h $resto min';
  }
}

class Recursos {
  final Porcentaje cpu;
  final Memoria memoria;
  final Disco disco;
  final Red red;
  final Arranque arranque;

  const Recursos({
    this.cpu = const Porcentaje(),
    this.memoria = const Memoria(),
    this.disco = const Disco(),
    this.red = const Red(),
    this.arranque = const Arranque(),
  });

  factory Recursos.fromJson(Object? json) {
    final m = _mapa(json);
    return Recursos(
      cpu: Porcentaje.fromJson(m['cpu']),
      memoria: Memoria.fromJson(m['memoria']),
      disco: Disco.fromJson(m['disco']),
      red: Red.fromJson(m['red']),
      arranque: Arranque.fromJson(m['arranque']),
    );
  }
}

class Porcentaje {
  final double? porCiento;
  const Porcentaje({this.porCiento});

  factory Porcentaje.fromJson(Object? json) =>
      Porcentaje(porCiento: _decimal(_mapa(json)['por_ciento']));
}

class Memoria {
  final double? porCiento;
  final int? usadaMb;
  final int? totalMb;
  final int? disponibleMb;
  final int? swapUsadaMb;
  final int? swapTotalMb;

  const Memoria({
    this.porCiento,
    this.usadaMb,
    this.totalMb,
    this.disponibleMb,
    this.swapUsadaMb,
    this.swapTotalMb,
  });

  factory Memoria.fromJson(Object? json) {
    final m = _mapa(json);
    return Memoria(
      porCiento: _decimal(m['por_ciento']),
      usadaMb: _entero(m['usada_mb']),
      totalMb: _entero(m['total_mb']),
      disponibleMb: _entero(m['disponible_mb']),
      swapUsadaMb: _entero(m['swap_usada_mb']),
      swapTotalMb: _entero(m['swap_total_mb']),
    );
  }
}

class Disco {
  final double? porCiento;
  final double? usadoGb;
  final double? totalGb;

  const Disco({this.porCiento, this.usadoGb, this.totalGb});

  factory Disco.fromJson(Object? json) {
    final m = _mapa(json);
    return Disco(
      porCiento: _decimal(m['por_ciento']),
      usadoGb: _decimal(m['usado_gb']),
      totalGb: _decimal(m['total_gb']),
    );
  }
}

class Red {
  final double? entradaMb;
  final double? salidaMb;
  const Red({this.entradaMb, this.salidaMb});

  factory Red.fromJson(Object? json) {
    final m = _mapa(json);
    return Red(
      entradaMb: _decimal(m['entrada_mb']),
      salidaMb: _decimal(m['salida_mb']),
    );
  }
}

class Arranque {
  final int? segundos;
  final String texto;
  const Arranque({this.segundos, this.texto = '—'});

  factory Arranque.fromJson(Object? json) {
    final m = _mapa(json);
    return Arranque(
      segundos: _entero(m['segundos']),
      texto: _cadena(m['texto'], '—'),
    );
  }
}

class Servicio {
  final String nombre;
  final String clave;
  final String descripcion;
  final String estado;
  final String estadoTexto;
  final String puerto;
  final String direccion;
  final String uptime;
  final String evento;

  const Servicio({
    this.nombre = 'Servicio',
    this.clave = '',
    this.descripcion = '',
    this.estado = 'desconocido',
    this.estadoTexto = 'Sin datos',
    this.puerto = '',
    this.direccion = '',
    this.uptime = '',
    this.evento = '',
  });

  factory Servicio.fromJson(Object? json) {
    final m = _mapa(json);
    final clave = _cadena(m['clave']);
    final puerto = _texto(m['puerto']);
    return Servicio(
      nombre: _cadena(m['nombre'], 'Servicio'),
      clave: clave,
      descripcion: _cadena(m['descripcion']),
      estado: _cadena(m['estado'], 'desconocido'),
      estadoTexto: _cadena(m['estado_texto'], 'Sin datos'),
      puerto: puerto,
      direccion: _cadena(m['direccion'], clave == 'ec2' ? puerto : ''),
      uptime: _cadena(m['uptime']),
      evento: _cadena(m['evento']),
    );
  }
}

List<Servicio> serviciosDesdeJson(Object? json) {
  final raiz = _mapa(json);
  final lista = json is List ? json : raiz['servicios'];
  return _mapas(lista).map(Servicio.fromJson).toList(growable: false);
}

class Sesiones {
  final int limite;
  final int activasReportadas;
  final List<Conexion> conexiones;

  /// La API no pudo leer las conexiones (respuesta `incompleto` sin
  /// `conexiones`): "no hay nadie" y "no se pudo saber" son cosas distintas, y
  /// los valores por defecto (0 y lista vacía) no deben pasar por la primera.
  final bool sinLeer;

  const Sesiones({
    this.limite = 0,
    this.activasReportadas = 0,
    this.conexiones = const [],
    this.sinLeer = false,
  });

  factory Sesiones.fromJson(
    Object? json, {
    bool incompleto = false,
    bool faltaBloque = false,
  }) {
    final m = _mapa(json);
    final sinLeer = incompleto && (faltaBloque || !m.containsKey('conexiones'));
    return Sesiones(
      sinLeer: sinLeer,
      limite: math.max(0, _entero(m['limite']) ?? 0),
      activasReportadas: math.max(0, _entero(m['activas']) ?? 0),
      conexiones: _mapas(
        m['conexiones'],
      ).map(Conexion.fromJson).toList(growable: false),
    );
  }

  int get enUso {
    final visibles = conexiones.where((c) => c.activa && !c.congelado).length;
    if (conexiones.isNotEmpty) return visibles;
    final reportadasSinCongelar = math.max(0, activasReportadas - congelados);
    return math.max(visibles, reportadasSinCongelar);
  }

  int get congelados => conexiones.where((c) => c.congelado).length;
  int get ocupados {
    final visibles = conexiones.where((c) => c.activa || c.congelado).length;
    if (conexiones.isNotEmpty) return visibles;
    final total = math.max(visibles, activasReportadas);
    return limite > 0 ? math.min(limite, total) : total;
  }

  /// Conexiones de las que el servidor no pudo leer el estado.
  int get sinDatos => conexiones.where((c) => c.sinDatos).length;

  /// La ocupación solo se conoce con capacidad informada y sin conexiones
  /// ilegibles: una conexión "Sin datos" puede estar ocupada, y contarla como
  /// libre sería inventar un hueco.
  bool get ocupacionConocida => !sinLeer && limite > 0 && sinDatos == 0;

  /// Escritorios retirados: su dueño tiene la cuenta deshabilitada (Retirar).
  /// Cada escritorio es de un único dueño, así que mientras esté retirado
  /// nadie puede usarlo: no es capacidad disponible aunque no tenga sesión.
  int get retirados => conexiones.where((c) => c.bloqueada).length;

  /// Retirados que `ocupados` no ha contado ya: sin sesión y sin congelar.
  /// Un retirado con la sesión todavía abierta ya va dentro de `ocupados`;
  /// restarlo otra vez de `libres` lo descontaría dos veces.
  int get retiradosFueraDeOcupados =>
      conexiones.where((c) => c.bloqueada && !c.activa && !c.congelado).length;

  int? get libres => ocupacionConocida
      ? math.max(0, limite - ocupados - retiradosFueraDeOcupados)
      : null;

  String get resumen {
    if (sinLeer) return 'Sin datos de escritorios';
    final disponibles = libres;
    final detalleLibres = disponibles == null
        ? (limite > 0 ? '$sinDatos sin datos' : 'capacidad no informada')
        : '$disponibles ${disponibles == 1 ? 'libre' : 'libres'}';
    final detalleRetirados = retirados > 0
        ? ' · $retirados ${retirados == 1 ? 'retirado' : 'retirados'}'
        : '';
    return '$enUso en uso · $congelados ${congelados == 1 ? 'congelado' : 'congelados'} · $detalleLibres$detalleRetirados';
  }

  /// Escritorios libres de la lista: los que el filtro "Libres" enseña. Una
  /// conexión sin datos no cuenta como libre.
  int get libresListados => conexiones.where((c) => c.libre).length;

  /// Resumen de la pantalla Escritorios: cuenta exactamente las filas que la
  /// lista enseña, no la capacidad del servidor. Con una lista vacía dice
  /// ceros, que es lo que se ve. Con `limite` sin informar no habla de libres
  /// (se mantiene "capacidad no informada", como `resumen`).
  String get resumenListado {
    if (sinLeer) return 'Sin datos de escritorios';
    final uso = conexiones.where((c) => c.activa && !c.congelado).length;
    final libresLista = libresListados;
    final sin = sinDatos;
    final partes = <String>[
      '$uso en uso',
      '$congelados ${congelados == 1 ? 'congelado' : 'congelados'}',
      limite > 0
          ? '$libresLista ${libresLista == 1 ? 'libre' : 'libres'}'
          : 'capacidad no informada',
      if (sin > 0) '$sin sin datos',
      if (retirados > 0)
        '$retirados ${retirados == 1 ? 'retirado' : 'retirados'}',
    ];
    return partes.join(' · ');
  }
}

class Conexion {
  final String conexion;
  final String id;
  final String puerto;
  final bool activa;
  final String? usuario;
  final String? propietario;
  final bool congelado;
  final bool escritorioListo;
  final String? desde;
  final String desdeTexto;
  final String estadoTexto;
  final String estado;

  /// La cuenta del alumno está deshabilitada (lo hace Retirar). Un servidor
  /// anterior no manda el campo: su ausencia vale `false`.
  final bool bloqueada;

  /// Cuándo terminó la última sesión, ya redactado por el servidor. Nulo si
  /// el servidor no lo manda o nunca hubo una: no se inventa.
  final String? ultimaSesionTexto;

  /// El servidor no pudo leer el estado de esta conexión (`estado:
  /// "desconocido"`) y no hay sesión ni congelado que lo desmientan. No es
  /// libre ni ocupada: no se sabe.
  bool get sinDatos => estado == 'desconocido' && !activa && !congelado;

  /// Libre con certeza: sin sesión, sin congelar, con el estado leído y sin
  /// retirar (un escritorio retirado no lo puede usar nadie).
  bool get libre => !activa && !congelado && !bloqueada && !sinDatos;

  const Conexion({
    this.conexion = 'Escritorio',
    this.id = '',
    this.puerto = '',
    this.activa = false,
    this.usuario,
    this.propietario,
    this.congelado = false,
    this.escritorioListo = false,
    this.desde,
    this.desdeTexto = '',
    this.estadoTexto = 'Sin datos',
    this.estado = 'desconocido',
    this.bloqueada = false,
    this.ultimaSesionTexto,
  });

  factory Conexion.fromJson(Object? json) {
    final m = _mapa(json);
    return Conexion(
      conexion: _cadena(m['conexion'], 'Escritorio'),
      id: _texto(m['id']),
      puerto: _texto(m['puerto']),
      activa: _booleano(m['activa']),
      usuario: _cadenaNula(m['usuario']),
      propietario: _cadenaNula(m['propietario']),
      congelado: _booleano(m['congelado']),
      escritorioListo: _booleano(m['escritorio_listo']),
      desde: _cadenaNula(m['desde']),
      desdeTexto: _cadena(m['desde_texto']),
      estadoTexto: _cadena(m['estado_texto'], 'Sin datos'),
      estado: _cadena(m['estado'], 'desconocido'),
      bloqueada: _booleano(m['bloqueada']),
      ultimaSesionTexto: _cadenaNula(m['ultima_sesion_texto']),
    );
  }
}

class Alerta {
  final String id;
  final String nivel;
  final String tono;
  final String que;
  final String consejo;
  final String estado;
  final String componente;
  final String servicio;
  final String desdeTexto;

  /// Cuándo empezó y, si ya se resolvió, cuándo terminó. Solo los manda un
  /// servidor con historial; con uno anterior quedan en null y la pantalla no
  /// dibuja ninguna hora.
  final DateTime? desde;
  final DateTime? hasta;

  /// Quién lo reconoció (solo si `estado` es 'reconocida').
  final String reconocidaPor;

  const Alerta({
    this.id = '',
    this.nivel = 'baja',
    this.tono = 'mute',
    this.que = 'Aviso sin descripción',
    this.consejo = '',
    this.estado = 'abierta',
    this.componente = '',
    this.servicio = '',
    this.desdeTexto = '',
    this.desde,
    this.hasta,
    this.reconocidaPor = '',
  });

  /// Los cuatro niveles salen del `tono` que ya mandaba la API: 'crit'
  /// (Crítico) y 'warn' (Atención) son incidencias y cuentan; 'mute'
  /// (Informativo) y 'ok' (Normal) no. Se decide por el tono y no por
  /// `estado` porque un servidor anterior marcaba como 'abierta' hasta el
  /// "Queda 1 escritorio libre".
  bool get esIncidencia => tono == 'warn' || tono == 'crit';

  /// Pendiente de atender y sin reconocer.
  bool get abierta => estado == 'abierta';
  bool get reconocida => estado == 'reconocida';
  bool get resuelta => estado == 'resuelta';

  /// Suma en la insignia de la barra, en "Ver los N avisos" y en la lista
  /// "Abiertas": una incidencia que nadie ha reconocido.
  bool get cuenta => esIncidencia && abierta;

  /// Informativo: se ve en Avisos, pero no suma. "Todo funciona bien" (tono
  /// 'ok') no es un aviso, es la ausencia de ellos, y tampoco entra aquí.
  bool get informativa => !esIncidencia && tono != 'ok' && !resuelta;

  /// Se puede reconocer: incidencia abierta que el servidor ha guardado (con
  /// `id`). Un servidor sin historial no manda `id`, y sin él no hay a qué
  /// llamar.
  bool get sePuedeReconocer => cuenta && id.isNotEmpty;

  factory Alerta.fromJson(Object? json) {
    final m = _mapa(json);
    final tono = _cadena(m['tono'], 'mute');
    return Alerta(
      id: _texto(m['id']),
      nivel: _cadena(m['nivel'], 'baja'),
      tono: tono,
      que: _cadena(m['que'], 'Aviso sin descripción'),
      consejo: _cadena(m['consejo']),
      // Un servidor anterior no manda `estado`: se deduce del tono. El tono
      // 'ok' es la entrada "Todo funciona bien", que no es un aviso pendiente.
      estado: _cadena(m['estado'], tono == 'ok' ? 'informativa' : 'abierta'),
      componente: _cadena(m['componente']),
      servicio: _cadena(m['servicio'] ?? m['srv']),
      desdeTexto: _cadena(m['desde_texto']),
      desde: _fechaEpoch(m['desde']),
      hasta: _fechaEpoch(m['hasta']),
      reconocidaPor: _cadena(m['reconocida_por']),
    );
  }
}

List<Alerta> alertasDesdeJson(Object? json) {
  final raiz = _mapa(json);
  final lista = json is List ? json : raiz['alertas'];
  return _mapas(lista).map(Alerta.fromJson).toList(growable: false);
}

/// Historial de `/api/v1/avisos`: los avisos (más reciente primero) y si hay
/// más de los que caben en la página.
class HistorialAvisos {
  final List<Alerta> avisos;
  final bool hayMas;
  const HistorialAvisos({this.avisos = const [], this.hayMas = false});

  factory HistorialAvisos.fromJson(Object? json) {
    final m = _mapa(json);
    return HistorialAvisos(
      avisos: _mapas(m['avisos']).map(Alerta.fromJson).toList(growable: false),
      hayMas: _booleano(m['hay_mas']),
    );
  }
}

int? _totalValido(int? n) => n != null && n >= 0 ? n : null;

class Actividad {
  final List<EventoActividad> eventos;
  final String? siguiente;

  /// Cuántos eventos hay en total con ese filtro. Nulo si el servidor es
  /// anterior y no lo declara: la pantalla no lo sustituye por un cero.
  final int? total;

  const Actividad({this.eventos = const [], this.siguiente, this.total});

  factory Actividad.fromJson(Object? json) {
    final raiz = _mapa(json);
    final lista = json is List ? json : (raiz['actividad'] ?? raiz['eventos']);
    final eventos = _mapas(lista)
        .map(EventoActividad.fromJson)
        .where((e) => e.esValido)
        .toList(growable: false);
    return Actividad(
      eventos: eventos,
      siguiente: _cadenaNula(raiz['siguiente_desde'] ?? raiz['siguiente']),
      total: _totalValido(_entero(raiz['total'])),
    );
  }
}

class EventoActividad {
  final DateTime? ts;
  final String quien;
  final String accion;
  final String objetivo;
  final String motivo;
  final String tipo;

  const EventoActividad({
    this.ts,
    this.quien = '',
    this.accion = '',
    this.objetivo = '',
    this.motivo = '',
    this.tipo = '',
  });

  factory EventoActividad.fromJson(Object? json) {
    final m = _mapa(json);
    return EventoActividad(
      ts: _fechaIso(m['ts']),
      quien: _cadena(m['quien']),
      accion: _cadena(m['accion']),
      objetivo: _cadena(m['objetivo']),
      motivo: _cadena(m['motivo']),
      tipo: _cadena(m['tipo']),
    );
  }

  bool get esValido =>
      ts != null ||
      quien.isNotEmpty ||
      accion.isNotEmpty ||
      objetivo.isNotEmpty;
}

Map<String, dynamic> _mapa(Object? valor) {
  if (valor is! Map) return const {};
  return {
    for (final entrada in valor.entries)
      if (entrada.key is String) entrada.key as String: entrada.value,
  };
}

Iterable<Map<String, dynamic>> _mapas(Object? valor) sync* {
  if (valor is! List) return;
  for (final item in valor) {
    if (item is Map) yield _mapa(item);
  }
}

String _cadena(Object? valor, [String respaldo = '']) =>
    valor is String && valor.trim().isNotEmpty ? valor.trim() : respaldo;

String? _cadenaNula(Object? valor) {
  final texto = _cadena(valor);
  return texto.isEmpty ? null : texto;
}

String _texto(Object? valor) {
  if (valor is String) return valor.trim();
  if (valor is num) return valor.toString();
  return '';
}

double? _decimal(Object? valor) {
  final numero = valor is num
      ? valor.toDouble()
      : valor is String
      ? double.tryParse(valor.trim())
      : null;
  return numero != null && numero.isFinite ? numero : null;
}

int? _entero(Object? valor) {
  if (valor is int) return valor;
  if (valor is num && valor.isFinite) return valor.toInt();
  if (valor is String) return int.tryParse(valor.trim());
  return null;
}

bool _booleano(Object? valor) {
  if (valor is bool) return valor;
  if (valor is num) return valor != 0;
  if (valor is String) {
    return {'true', '1', 'sí', 'si'}.contains(valor.toLowerCase());
  }
  return false;
}

DateTime? _fechaEpoch(Object? valor) {
  final numero = _decimal(valor);
  if (numero == null || numero <= 0) return null;
  final milisegundos = numero >= 100000000000
      ? numero.round()
      : (numero * 1000).round();
  // DateTime solo admite ±8,64e15 ms; un valor mayor lanzaría RangeError y
  // tiraría todo el parseo del estado por un campo que es solo decorativo.
  if (milisegundos.abs() > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(milisegundos);
}

DateTime? _fechaIso(Object? valor) {
  final texto = _cadenaNula(valor);
  return texto == null ? null : DateTime.tryParse(texto);
}
