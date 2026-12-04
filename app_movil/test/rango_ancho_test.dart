// El pliego pide las ocho pantallas "sin desbordes entre 320 y 430 px de
// ancho, y con textScale hasta 1.3". Las pruebas de maquetacion que ya
// existian solo estrechan (320 px); aqui se recorren los dos bordes del rango,
// en claro y oscuro, con texto normal y al 130 %, mas la pantalla de PIN.
//
// Lo que se afirma es que Flutter no lance ninguna excepcion de maquetacion
// (RenderFlex overflowed y similares). Que se vea bien lo cubren los golden.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/bloqueo.dart';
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
    ),
    Servicio(
      nombre: 'Guacamole',
      clave: 'guacamole',
      descripcion: 'Portal web para abrir los escritorios.',
      estado: 'ok',
      estadoTexto: 'Operativo',
      puerto: '8080',
    ),
  ],
  sesiones: Sesiones(
    limite: 4,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-con-un-nombre-bastante-largo-1',
        activa: true,
        usuario: 'alumno.con.apellido.largo',
        propietario: 'alumno.con.apellido.largo',
        desdeTexto: 'hace 47 min',
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Maestro-1',
        activa: true,
        congelado: true,
        propietario: 'maestro1',
        desdeTexto: 'hace 5 min',
        estado: 'warn',
        estadoTexto: 'Congelado',
      ),
      Conexion(conexion: 'PC-Alumno-3', estado: 'mute', estadoTexto: 'Libre'),
    ],
  ),
  alertas: [
    Alerta(
      id: 'memoria',
      nivel: 'media',
      tono: 'warn',
      que: 'La memoria del servidor está casi llena',
      consejo: 'Cierra los escritorios que no se estén usando.',
      estado: 'abierta',
      componente: 'Servidor',
      servicio: 'ec2',
      desdeTexto: 'hace 12 min',
    ),
  ],
);

/// Responde sin red con lo justo para que Actividad y Avisos pinten filas.
class _ApiLocal extends Api {
  _ApiLocal() : super('https://lab.aulasremotas.net', 't');

  @override
  Future<Map<String, dynamic>> actividad({
    String tipo = 'todo',
    int limite = 50,
    String? desde,
  }) async => {
    'actividad': [
      {
        'ts': DateTime.now().toIso8601String(),
        'quien': 'maestro.con.nombre.largo',
        'accion': 'escritorio_congelado',
        'objetivo': 'PC-Alumno-con-un-nombre-bastante-largo-1',
        'motivo': 'Pausa de la práctica para explicar el siguiente ejercicio',
        'tipo': 'sesiones',
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> avisos({
    String estado = 'resuelta',
    int limite = 50,
  }) async => {'avisos': <Map<String, dynamic>>[]};
}

Widget _pantalla(String nombre) => switch (nombre) {
  'bienvenida' => PantallaBienvenida(onContinuar: () async {}),
  'acceso' => PantallaAcceso(onEntrar: (_, _) async {}),
  'laboratorio' ||
  'sistema' ||
  'escritorios' ||
  'actividad' ||
  'avisos' => PanelNuevo(
    api: _ApiLocal(),
    datosIniciales: _estado,
    cargarAlIniciar: false,
    tabInicial: const [
      'laboratorio',
      'sistema',
      'escritorios',
      'actividad',
      'avisos',
    ].indexOf(nombre),
    onSesionCaducada: (_) async {},
  ),
  'cuenta' => PantallaCuenta(onCerrarSesion: () async {}),
  'bloqueo' => PantallaBloqueo(onEntrar: () {}),
  _ => throw ArgumentError.value(nombre),
};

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
    'bloqueo',
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://lab.aulasremotas.net';
    ajustes.token = 't';
    ajustes.usuario = 'admin';
    ajustes.lambdaUrl = 'https://control.example.test/';
    sesionAdminSupabase();
    Biometria.restablecer();
    Biometria.simularDisponible = () async => false;
  });

  tearDown(Biometria.restablecer);

  // 320 es el borde estrecho y 430 el ancho; 360 y 390 son los telefonos de
  // verdad intermedios. Alto de 800: lo que importa aqui es el ancho.
  for (final ancho in [320.0, 360.0, 390.0, 430.0]) {
    for (final escala in [1.0, 1.3]) {
      for (final oscuro in [false, true]) {
        for (final nombre in pantallas) {
          testWidgets(
            '$nombre a ${ancho.toInt()} px, texto $escala, oscuro: $oscuro',
            (tester) async {
              tester.view.physicalSize = Size(ancho, 800);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.reset);
              ajustes.oscuro = oscuro;

              await tester.pumpWidget(
                MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: temaAulaRemota(oscuro),
                  builder: (c, h) => MediaQuery(
                    data: MediaQuery.of(
                      c,
                    ).copyWith(textScaler: TextScaler.linear(escala)),
                    child: h!,
                  ),
                  home: _pantalla(nombre),
                ),
              );
              await tester.pump(const Duration(milliseconds: 250));
              await tester.pump(const Duration(milliseconds: 250));
              await tester.pump(const Duration(milliseconds: 500));
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox());
            },
          );
        }
      }
    }
  }
}
