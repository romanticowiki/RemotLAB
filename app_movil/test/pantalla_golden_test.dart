// Capturas de regresión de las ocho pantallas del rediseño AR-77.
//
// Todas usan datos deterministas o una API local simulada: nunca contactan el
// laboratorio. Regenerar únicamente después de revisar visualmente el cambio:
//   flutter test --update-goldens test/pantalla_golden_test.dart

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/main.dart';
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/pantallas.dart';
import 'ayudas_supabase.dart';

const _estado = EstadoAula(
  estado: 'warn',
  estadoTexto: 'Atención',
  mensaje: 'El laboratorio funciona, pero la memoria necesita atención.',
  recursos: Recursos(
    cpu: Porcentaje(porCiento: 42),
    memoria: Memoria(
      porCiento: 85,
      usadaMb: 871,
      totalMb: 1024,
      disponibleMb: 153,
    ),
    disco: Disco(porCiento: 41, usadoGb: 12.3, totalGb: 30),
    red: Red(entradaMb: 218, salidaMb: 95),
    arranque: Arranque(segundos: 8050, texto: '2 h 14 min'),
  ),
  servicios: [
    Servicio(
      nombre: 'Servidor',
      clave: 'ec2',
      descripcion: 'La máquina en la nube donde vive el laboratorio.',
      estado: 'ok',
      estadoTexto: 'Operativo',
      direccion: '10.0.77.58',
      uptime: '2 h 14 min',
      evento: 'Encendido desde hace 2 h 14 min.',
    ),
    Servicio(
      nombre: 'Caddy',
      clave: 'caddy',
      descripcion: 'Termina TLS y dirige cada petición.',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '443',
      evento: 'Certificado vigente.',
    ),
    Servicio(
      nombre: 'Guacamole',
      clave: 'guacamole',
      descripcion: 'Portal web para abrir los escritorios.',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '8080',
      evento: 'Respondió correctamente.',
    ),
    Servicio(
      nombre: 'guacd',
      clave: 'guacd',
      descripcion: 'Traduce la sesión web al protocolo remoto.',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '4822',
      evento: 'Tres conexiones atendidas.',
    ),
    Servicio(
      nombre: 'MariaDB',
      clave: 'mariadb',
      descripcion: 'Guarda usuarios, permisos y conexiones.',
      estado: 'warn',
      estadoTexto: 'Atención',
      puerto: '3306',
      evento: 'La memoria disponible es reducida.',
    ),
    Servicio(
      nombre: 'Docker',
      clave: 'docker',
      descripcion: 'Mantiene aislados los servicios del laboratorio.',
      estado: 'ok',
      estadoTexto: 'Operativo',
      evento: 'Seis contenedores activos.',
    ),
  ],
  sesiones: Sesiones(
    limite: 4,
    activasReportadas: 3,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-1',
        id: '1',
        puerto: '5901',
        activa: true,
        usuario: 'alumno1',
        propietario: 'alumno1',
        escritorioListo: true,
        desde: '2026-11-30 13:05:11',
        desdeTexto: 'hace 47 min',
        estadoTexto: 'En uso',
        estado: 'live',
      ),
      Conexion(
        conexion: 'PC-Alumno-2',
        id: '2',
        puerto: '5902',
        activa: true,
        usuario: 'alumno2',
        propietario: 'alumno2',
        escritorioListo: true,
        desde: '2026-11-30 13:28:00',
        desdeTexto: 'hace 24 min',
        estadoTexto: 'En uso',
        estado: 'live',
      ),
      Conexion(
        conexion: 'PC-Maestro-1',
        id: '3',
        puerto: '5903',
        propietario: 'maestro1',
        congelado: true,
        escritorioListo: true,
        desde: '2026-11-30 12:42:00',
        desdeTexto: 'hace 1 h 10 min',
        estadoTexto: 'Congelado',
        estado: 'warn',
      ),
      Conexion(
        conexion: 'PC-Alumno-3',
        id: '4',
        puerto: '5904',
        escritorioListo: true,
        estadoTexto: 'Libre',
        estado: 'mute',
      ),
    ],
  ),
  alertas: [
    Alerta(
      id: 'memoria',
      nivel: 'alta',
      tono: 'warn',
      que: 'La memoria está cerca de su límite',
      consejo: 'Revisa los escritorios detenidos antes de abrir otro.',
      estado: 'abierta',
      componente: 'MariaDB',
      servicio: 'mariadb',
      desdeTexto: 'hace 30 min',
    ),
    Alerta(
      id: 'tls',
      nivel: 'baja',
      tono: 'ok',
      que: 'El certificado fue renovado',
      consejo: 'No hace falta ninguna acción.',
      estado: 'resuelta',
      componente: 'Caddy',
      servicio: 'caddy',
      desdeTexto: 'ayer',
    ),
  ],
);

class _ApiGolden extends Api {
  _ApiGolden() : super('https://lab.aulasremotas.net', 'token-de-prueba');

  @override
  Future<Map<String, dynamic>> actividad({
    String tipo = 'todo',
    int limite = 50,
    String? desde,
  }) async {
    final hoy = DateTime.now();
    String fecha(int dias, int hora, int minuto) {
      final dia = DateTime(hoy.year, hoy.month, hoy.day - dias, hora, minuto);
      return dia.toIso8601String();
    }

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
}

Widget _marco(Widget child, {required bool oscuro}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: temaAulaRemota(oscuro),
  home: child,
);

Widget _pantalla(String nombre) => switch (nombre) {
  'bienvenida' => PantallaBienvenida(onContinuar: () async {}),
  'acceso' => PantallaAcceso(onEntrar: (_, _) async {}),
  'laboratorio' => PanelNuevo(
    api: _ApiGolden(),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    onSesionCaducada: (_) async {},
  ),
  'sistema' => PanelNuevo(
    api: _ApiGolden(),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    tabInicial: 1,
    onSesionCaducada: (_) async {},
  ),
  'escritorios' => PanelNuevo(
    api: _ApiGolden(),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    tabInicial: 2,
    onSesionCaducada: (_) async {},
  ),
  'actividad' => PanelNuevo(
    api: _ApiGolden(),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    tabInicial: 3,
    onSesionCaducada: (_) async {},
  ),
  'avisos' => PanelNuevo(
    api: _ApiGolden(),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    tabInicial: 4,
    onSesionCaducada: (_) async {},
  ),
  'cuenta' => PantallaCuenta(onCerrarSesion: () async {}),
  _ => throw ArgumentError.value(nombre),
};

void _prepararAjustes(bool oscuro) {
  ajustes.servidor = 'https://lab.aulasremotas.net';
  ajustes.token = 'token-de-prueba';
  ajustes.usuario = 'admin';
  sesionAdminSupabase();
  ajustes.lambdaUrl = 'https://control.example.test/';
  ajustes.oscuro = oscuro;
  ajustes.avisoEncendido = true;
}

void main() {
  const pantallas = [
    'bienvenida',
    'acceso',
    'laboratorio',
    'sistema',
    'escritorios',
    'actividad',
    'avisos',
    'cuenta',
  ];

  for (final oscuro in [false, true]) {
    final modo = oscuro ? 'oscuro' : 'claro';
    for (final nombre in pantallas) {
      testWidgets('$nombre en tema $modo', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        _prepararAjustes(oscuro);

        await tester.pumpWidget(_marco(_pantalla(nombre), oscuro: oscuro));
        // Actividad resuelve un Future local. Duración fija evita bloquearse
        // con indicadores que animan indefinidamente.
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 250));
        // Los arcos de los medidores tardan 0,9 s en llegar a su valor: la foto
        // se toma con ellos asentados, no a mitad de camino.
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('golden/pantallas/${nombre}_$modo.png'),
        );
      });
    }
  }
}
