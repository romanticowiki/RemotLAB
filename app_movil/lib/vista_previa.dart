// Vista previa local: `flutter run -t lib/vista_previa.dart`.
// No hace peticiones de red; usa el tema y las pantallas de producción.
//
// El tema claro/oscuro NO se guarda aparte: el botón de la vista previa y el
// selector de "Apariencia" de la pantalla Cuenta escriben y leen el mismo
// `ajustes.oscuro`. Un selector que marca "Claro" mientras la pantalla está
// en oscuro sería la misma mentira que un tema distinto del de producción.
// (Como `ajustes.guardar` persiste, la preferencia queda también en la app
// real, que comparte paquete con la vista previa.)

import 'dart:async';

import 'package:flutter/material.dart';

import 'main.dart' show temaAulaRemota;
import 'modelos.dart';
import 'movimiento.dart';
import 'nucleo.dart';
import 'pantallas.dart';

const _demo = EstadoAula(
  estado: 'warn',
  estadoTexto: 'Atención',
  mensaje: 'La memoria está casi llena.',
  recursos: Recursos(
    cpu: Porcentaje(porCiento: 63),
    memoria: Memoria(porCiento: 85, usadaMb: 871, totalMb: 1024),
    disco: Disco(porCiento: 41, usadoGb: 12, totalGb: 30),
    arranque: Arranque(texto: '2 h 14 min'),
  ),
  servicios: [
    Servicio(
      nombre: 'Servidor',
      clave: 'ec2',
      estado: 'ok',
      estadoTexto: 'Operativo',
      direccion: '10.0.77.58',
      descripcion: 'La máquina en la nube donde vive todo el laboratorio.',
      evento: 'Encendido desde hace 2 h 14 min.',
    ),
    Servicio(
      nombre: 'Entrada web',
      clave: 'caddy',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '80, 443',
      descripcion: 'Recibe las visitas de internet y pone el candado.',
      evento: 'Sin incidencias desde el último arranque.',
    ),
    Servicio(
      nombre: 'Portal',
      clave: 'guacamole',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '8080',
      descripcion: 'La página donde entran alumnos y maestros.',
      evento: '3 inicios de sesión en la última hora.',
    ),
    Servicio(
      nombre: 'Traductor',
      clave: 'guacd',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '4822',
      descripcion: 'Convierte el escritorio en algo que el navegador entiende.',
      evento: '2 sesiones en curso.',
    ),
    Servicio(
      nombre: 'Base de datos',
      clave: 'mariadb',
      estado: 'warn',
      estadoTexto: 'Lenta',
      puerto: '3306',
      descripcion: 'Guarda los usuarios, sus permisos y el historial.',
      evento: 'Las consultas tardan más de lo normal desde las 17:10.',
    ),
    Servicio(
      nombre: 'Escritorios',
      clave: 'vnc',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '5902-5905',
      descripcion: 'Las sesiones gráficas de cada usuario.',
      evento: '3 sesiones activas.',
    ),
  ],
  sesiones: Sesiones(
    limite: 4,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-1',
        activa: true,
        usuario: 'alumno1',
        propietario: 'alumno1',
        puerto: '5902',
        escritorioListo: true,
        desde: '2026-11-30 17:05:11',
        desdeTexto: 'hace 47 min',
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Alumno-2',
        activa: true,
        usuario: 'alumno2',
        propietario: 'alumno2',
        puerto: '5903',
        escritorioListo: true,
        desde: '2026-11-30 17:30:02',
        desdeTexto: 'hace 12 min',
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Maestro-1',
        activa: true,
        congelado: true,
        usuario: 'maestro1',
        propietario: 'maestro1',
        puerto: '5904',
        escritorioListo: true,
        desde: '2026-11-30 17:37:40',
        desdeTexto: 'hace 5 min',
        estado: 'warn',
        estadoTexto: 'Congelado',
      ),
      Conexion(
        conexion: 'PC-Alumno-3',
        puerto: '5905',
        escritorioListo: true,
        estado: 'mute',
        estadoTexto: 'Libre',
      ),
    ],
  ),
  alertas: [
    Alerta(
      nivel: 'alta',
      tono: 'warn',
      que: 'La memoria está casi llena',
      consejo:
          'Queda un escritorio libre. Si alguien entra, las sesiones abiertas pueden ir lentas.',
      estado: 'abierta',
      componente: 'Servidor',
      servicio: 'ec2',
    ),
    Alerta(
      nivel: 'media',
      tono: 'warn',
      que: 'La base de datos responde lenta',
      consejo:
          'Entrar al portal tarda más de lo normal. Quien ya está dentro no lo nota.',
      estado: 'abierta',
      componente: 'Base de datos',
      servicio: 'mariadb',
    ),
  ],
  apagado: ApagadoPrevisto(
    hora: '22:30',
    inactividadMin: 40,
    faltanSeg: 4 * 3600 + 48 * 60,
  ),
);

const _vacio = EstadoAula(sesiones: Sesiones(limite: 4));

void main() {
  ajustes.servidor = 'https://vista-previa.invalid';
  ajustes.token = 'token-local-no-real';
  ajustes.origen = 'supabase';
  ajustes.permisos = {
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
  };
  ajustes.usuario = 'admin';
  ajustes.rol = 'admin';
  ajustes.lambdaUrl = 'https://control.vista-previa.invalid';
  ajustes.refrescoSeg = 3600;
  ajustes.sesionVence = null;
  runApp(const VistaPrevia());
}

class _ApiPrevia extends Api {
  final String escenario;

  _ApiPrevia([this.escenario = 'normal'])
    : super('https://vista-previa.invalid', 'token-local-no-real');

  @override
  Future<Map<String, dynamic>> estado() async {
    if (escenario == 'pendiente') {
      return Completer<Map<String, dynamic>>().future;
    }
    if (escenario == 'error') {
      throw ApiError(
        'No se pudo consultar el laboratorio',
        'Comprueba el servicio de supervisión.',
        502,
      );
    }
    return _estadoJson;
  }

  @override
  Future<Map<String, dynamic>> actividad({
    String tipo = 'todo',
    int limite = 50,
    String? desde,
  }) async {
    final hoy = DateTime.now();
    String fecha(int dias, int hora, int minuto) => DateTime(
      hoy.year,
      hoy.month,
      hoy.day - dias,
      hora,
      minuto,
    ).toIso8601String();
    return {
      'actividad': [
        {
          'ts': fecha(0, 18, 42),
          'quien': 'maestro1',
          'accion': 'escritorio_congelado',
          'objetivo': 'PC-Maestro-1',
          'motivo': 'Pausa de la práctica',
          'tipo': 'sesiones',
        },
        {
          'ts': fecha(0, 17, 20),
          'quien': 'sistema',
          'accion': 'memoria_alta',
          'objetivo': 'Servidor',
          'motivo': '85 % usado',
          'tipo': 'sistema',
        },
        {
          'ts': fecha(1, 22, 3),
          'quien': 'admin',
          'accion': 'sesion_iniciada',
          'objetivo': 'panel móvil',
          'tipo': 'seguridad',
        },
      ],
    };
  }

  @override
  Future<EstadoServidorLambda> controlarServidor({
    required String url,
    required String accion,
  }) async => const EstadoServidorLambda(
    estado: 'pending',
    mensaje: 'Acción simulada para la vista previa.',
  );
}

const _estadoJson = <String, dynamic>{
  'estado': 'warn',
  'estado_texto': 'Atención',
  'mensaje': 'La memoria está casi llena.',
  'recursos': {
    'cpu': {'por_ciento': 63},
    'memoria': {'por_ciento': 85, 'usada_mb': 871, 'total_mb': 1024},
    'disco': {'por_ciento': 41, 'usado_gb': 12, 'total_gb': 30},
    'arranque': {'texto': '2 h 14 min'},
  },
  'servicios': <Object>[],
  'sesiones': {'limite': 4, 'activas': 0, 'conexiones': <Object>[]},
  'alertas': <Object>[],
};

class VistaPrevia extends StatefulWidget {
  const VistaPrevia({super.key});

  @override
  State<VistaPrevia> createState() => _VistaPreviaState();
}

class _VistaPreviaState extends State<VistaPrevia> {
  bool _selectorVisible = true;
  int _pantalla = 0;

  static const _nombres = [
    'Bienvenida',
    'Acceso',
    'Laboratorio',
    'Sistema',
    'Escritorios',
    'Actividad',
    'Avisos',
    'Cuenta',
    'Cargando',
    'Refrescando',
    'Vacío',
    'Error de API',
    'Sin conexión',
    'Sesión caducada',
    'Apagado / Encendiendo',
  ];

  @override
  void initState() {
    super.initState();
    ajustes.addListener(_alCambiarAjustes);
  }

  @override
  void dispose() {
    ajustes.removeListener(_alCambiarAjustes);
    super.dispose();
  }

  void _alCambiarAjustes() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: temaAulaRemota(ajustes.oscuro),
      home: Builder(
        builder: (context) {
          final sinAnimaciones = MediaQuery.disableAnimationsOf(context);
          final duracion = sinAnimaciones
              ? Duration.zero
              : const Duration(milliseconds: 220);
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onLongPress: () => setState(() => _selectorVisible = true),
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedSwitcher(
                  duration: duracion,
                  switchInCurve: curvaAr,
                  switchOutCurve: curvaAr,
                  transitionBuilder: (child, animation) {
                    final desplazamiento = sinAnimaciones
                        ? const Offset(0, 0)
                        : const Offset(0.025, 0);
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween(
                          begin: desplazamiento,
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: KeyedSubtree(
                    key: ValueKey(_pantalla),
                    child: _cuerpo(),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_selectorVisible,
                    child: AnimatedOpacity(
                      opacity: _selectorVisible ? 1 : 0,
                      duration: sinAnimaciones
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: curvaAr,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: SafeArea(
                          minimum: const EdgeInsets.all(12),
                          child: _Selector(
                            nombre: _nombres[_pantalla],
                            oscuro: ajustes.oscuro,
                            onAnterior: _anterior,
                            onSiguiente: _siguiente,
                            onTema: () => ajustes.guardar(o: !ajustes.oscuro),
                            onOcultar: () =>
                                setState(() => _selectorVisible = false),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _anterior() => setState(
    () => _pantalla = (_pantalla - 1 + _nombres.length) % _nombres.length,
  );

  void _siguiente() =>
      setState(() => _pantalla = (_pantalla + 1) % _nombres.length);

  Widget _panel({
    int tab = 0,
    EstadoAula? datos = _demo,
    bool cargar = false,
    bool apagado = false,
    String api = 'normal',
  }) => PanelNuevo(
    api: _ApiPrevia(api),
    datosIniciales: datos,
    cargarAlIniciar: cargar,
    servidorApagadoInicial: apagado,
    tabInicial: tab,
    onSesionCaducada: (_) async {},
  );

  Widget _cuerpo() => switch (_pantalla) {
    0 => PantallaBienvenida(onContinuar: () async {}),
    1 => PantallaAcceso(onEntrar: (_, _) async {}),
    2 => _panel(),
    3 => _panel(tab: 1),
    4 => _panel(tab: 2),
    5 => _panel(tab: 3),
    6 => _panel(tab: 4),
    7 => PantallaCuenta(onCerrarSesion: () async {}),
    8 => _panel(datos: null),
    9 => _panel(cargar: true, api: 'pendiente'),
    10 => _panel(tab: 2, datos: _vacio),
    11 => _panel(datos: null, cargar: true, api: 'error'),
    12 => _panel(cargar: true, api: 'error'),
    13 => PantallaAcceso(
      mensajeInicial: 'Tu sesión caducó. Inicia sesión de nuevo.',
      onEntrar: (_, _) async {},
    ),
    _ => _panel(datos: null, api: 'pendiente', apagado: true),
  };
}

class _Selector extends StatelessWidget {
  final String nombre;
  final bool oscuro;
  final VoidCallback onAnterior;
  final VoidCallback onSiguiente;
  final VoidCallback onTema;
  final VoidCallback onOcultar;

  const _Selector({
    required this.nombre,
    required this.oscuro,
    required this.onAnterior,
    required this.onSiguiente,
    required this.onTema,
    required this.onOcultar,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).extension<Tono>()!;
    return Material(
      color: t.surface2,
      shape: const StadiumBorder(),
      elevation: 3,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: onAnterior,
            tooltip: 'Escenario anterior',
            icon: const Icon(Icons.chevron_left),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              nombre,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          IconButton(
            onPressed: onSiguiente,
            tooltip: 'Escenario siguiente',
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            onPressed: onTema,
            tooltip: oscuro ? 'Pasar a claro' : 'Pasar a oscuro',
            icon: Icon(oscuro ? Icons.light_mode : Icons.dark_mode),
          ),
          IconButton(
            onPressed: onOcultar,
            tooltip: 'Ocultar controles',
            icon: const Icon(Icons.visibility_off_outlined),
          ),
        ],
      ),
    );
  }
}
