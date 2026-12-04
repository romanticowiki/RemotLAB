// Tolerancia a datos ausentes. La API ya no inventa valores cuando no puede
// leer algo: manda `cpu`/`red`/`arranque` como `{}`, omite `congelado` y
// `bloqueada`, marca servicios como "Sin datos" y cada conexión ilegible con
// `estado: "desconocido"`. La app tiene que pintarlo todo sin romperse y sin
// rellenar el hueco con un cero ni con un "libre" que nadie sabe.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

/// Lo que manda la API cuando no pudo leer nada.
Map<String, dynamic> _jsonSinDatos() => {
  'estado': 'desconocido',
  'estado_texto': 'Sin datos',
  'recursos': {
    'cpu': {},
    'memoria': {},
    'disco': {},
    'red': {},
    'arranque': {},
  },
  'servicios': [
    {
      'nombre': 'Contenedor',
      'clave': 'guacamole',
      'estado': 'desconocido',
      'estado_texto': 'Sin datos',
    },
    {
      'nombre': 'Escritorios',
      'clave': 'vnc',
      'estado': 'desconocido',
      'estado_texto': 'Sin datos',
    },
  ],
  'sesiones': {
    'limite': 4,
    'activas': 0,
    // Sin `congelado` ni `bloqueada`.
    'conexiones': [
      {
        'conexion': 'PC-Alumno-1',
        'estado_texto': 'Sin datos',
        'estado': 'desconocido',
      },
      {
        'conexion': 'PC-Alumno-2',
        'estado_texto': 'Sin datos',
        'estado': 'desconocido',
      },
    ],
  },
};

Widget _panel(EstadoAula datos, int tab) => MaterialApp(
  theme: temaAulaRemota(false),
  home: PanelNuevo(
    api: Api('https://x.test', 't'),
    datosIniciales: datos,
    cargarAlIniciar: false,
    tabInicial: tab,
    onSesionCaducada: (_) async {},
  ),
);

Finder _etiqueta(String texto) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == texto,
);

Finder _etiquetaQueEmpieza(String texto) => find.byWidgetPredicate(
  (w) => w is Semantics && (w.properties.label ?? '').startsWith(texto),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://x.test';
    ajustes.token = 't';
    ajustes.usuario = 'admin';
    sesionAdminSupabase();
    ajustes.oscuro = false;
  });

  group('modelo', () {
    test('cpu, red y arranque como {} quedan en "sin dato", no en cero', () {
      final e = EstadoAula.fromJson(_jsonSinDatos());
      expect(e.recursos.cpu.porCiento, isNull);
      expect(e.recursos.red.entradaMb, isNull);
      expect(e.recursos.red.salidaMb, isNull);
      expect(e.recursos.arranque.segundos, isNull);
      expect(e.recursos.arranque.texto, '—');
      expect(tonoPorcentaje(e.recursos.cpu.porCiento), TonoMedidor.sinDato);
    });

    test('sin congelado ni bloqueada la conexión es "sin datos", no libre', () {
      final e = EstadoAula.fromJson(_jsonSinDatos());
      final c = e.sesiones.conexiones.first;
      expect(c.sinDatos, isTrue);
      expect(c.libre, isFalse);
      expect(e.sesiones.sinDatos, 2);
      // La capacidad no se puede restar: puede haber alumnos en ellas.
      expect(e.sesiones.ocupacionConocida, isFalse);
      expect(e.sesiones.libres, isNull);
      expect(tonoEscritorios(e.sesiones.libres), TonoMedidor.sinDato);
      expect(e.sesiones.resumen, '0 en uso · 0 congelados · 2 sin datos');
      expect(
        e.sesiones.resumenListado,
        '0 en uso · 0 congelados · 0 libres · 2 sin datos',
      );
    });

    test('una conexión con sesión o congelada nunca es "sin datos"', () {
      expect(
        const Conexion(activa: true, estado: 'desconocido').sinDatos,
        isFalse,
      );
      expect(
        const Conexion(congelado: true, estado: 'desconocido').sinDatos,
        isFalse,
      );
      expect(const Conexion(estado: 'mute').libre, isTrue);
    });

    test('contenedor y escritorios "Sin datos" se leen tal cual', () {
      final e = EstadoAula.fromJson(_jsonSinDatos());
      expect(e.servicios.map((s) => s.estadoTexto), ['Sin datos', 'Sin datos']);
      expect(e.servicios.map((s) => s.estado), everyElement('desconocido'));
    });
  });

  testWidgets(
    'Sistema: sin procesador ni arranque, no pinta 0 % ni "Encendido"',
    (tester) async {
      await tester.pumpWidget(_panel(EstadoAula.fromJson(_jsonSinDatos()), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      expect(_etiqueta('Procesador sin datos'), findsOneWidget);
      expect(_etiqueta('Memoria sin datos'), findsOneWidget);
      expect(_etiqueta('Disco sin datos'), findsOneWidget);
      expect(_etiquetaQueEmpieza('Procesador al'), findsNothing);
      expect(find.text('—'), findsNWidgets(3));
      expect(find.text('0'), findsNothing);
      expect(find.text('%'), findsNothing);
      expect(find.textContaining('Encendido hace'), findsNothing);

      // Dos servicios sin datos: se dice así, no "necesitan atención" ni
      // "Los seis, bien".
      expect(find.text('2 sin datos'), findsOneWidget);
      expect(find.textContaining('necesita'), findsNothing);
      expect(find.textContaining('bien'), findsNothing);
      expect(find.text('Contenedor'), findsOneWidget);
      expect(find.text('Sin datos'), findsNWidgets(2));
    },
  );

  testWidgets('Sistema: un servicio caído y otro sin datos no se mezclan', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        const EstadoAula(
          servicios: [
            Servicio(nombre: 'Caddy', estado: 'crit', estadoTexto: 'Caído'),
            Servicio(nombre: 'Contenedor'),
          ],
        ),
        1,
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('1 necesita atención · 1 sin datos'), findsOneWidget);
  });

  testWidgets('Inicio: sin datos no inventa ceros ni escritorios libres', (
    tester,
  ) async {
    await tester.pumpWidget(_panel(EstadoAula.fromJson(_jsonSinDatos()), 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);

    expect(_etiqueta('Procesador sin datos'), findsOneWidget);
    expect(_etiqueta('Escritorios sin datos'), findsOneWidget);
    expect(find.textContaining('libres'), findsOneWidget);
    expect(
      find.text('0 en uso · 0 congelados · 0 libres · 2 sin datos'),
      findsOneWidget,
    );
    expect(find.textContaining('4 libres'), findsNothing);
    expect(find.text('Todos responden con normalidad.'), findsNothing);
    expect(find.text('Contenedor: Sin datos'), findsOneWidget);
  });

  testWidgets(
    'Escritorios: conexiones sin datos no salen como libres ni con acciones',
    (tester) async {
      await tester.pumpWidget(_panel(EstadoAula.fromJson(_jsonSinDatos()), 2));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);

      expect(find.text('PC-Alumno-1'), findsOneWidget);
      expect(find.text('PC-Alumno-2'), findsOneWidget);
      expect(find.text('Sin datos'), findsNWidgets(2));
      expect(find.text('Libre'), findsNothing);
      expect(
        find.text('0 en uso · 0 congelados · 0 libres · 2 sin datos'),
        findsOneWidget,
      );

      // Abrir una fila: sin acciones que dependan de un estado desconocido.
      await tester.tap(find.text('PC-Alumno-1'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Congelar'), findsNothing);
      expect(find.text('Retirar'), findsNothing);
      expect(find.text('Observar'), findsNothing);
      expect(find.text('Readmitir'), findsNothing);
      expect(find.text('Retirado'), findsNothing);
      expect(find.textContaining('Última sesión'), findsNothing);

      // Y el filtro "Libres" no las cuenta.
      await tester.tap(find.text('Libres').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('No hay escritorios libres'), findsOneWidget);
      expect(find.text('PC-Alumno-1'), findsNothing);
    },
  );

  testWidgets('el estado general "Sin datos" se pinta sin romperse', (
    tester,
  ) async {
    await tester.pumpWidget(_panel(const EstadoAula(), 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('Sin datos'), findsWidgets);
  });

  incompletoMain();
}

/// Respuesta que la API manda cuando el plazo de 9 s se agota: sin `activas`
/// ni `conexiones`, y con `incompleto` y `faltan`.
Map<String, dynamic> _jsonIncompleto() => {
  'estado': 'ok',
  'estado_texto': 'Operativo',
  'incompleto': true,
  'faltan': ['servicios', 'sesiones'],
  'recursos': {
    'cpu': {'por_ciento': 12},
  },
  'sesiones': {'limite': 4},
};

void incompletoMain() {
  group('respuesta incompleta (incompleto / faltan)', () {
    test('modelo: lee incompleto y faltan; sin ellos valen false y []', () {
      final e = EstadoAula.fromJson(_jsonIncompleto());
      expect(e.incompleto, isTrue);
      expect(e.faltan, ['servicios', 'sesiones']);
      final normal = EstadoAula.fromJson({'estado': 'ok'});
      expect(normal.incompleto, isFalse);
      expect(normal.faltan, isEmpty);
    });

    test('activas y conexiones ausentes con incompleto NO son 0 y []', () {
      final s = EstadoAula.fromJson(_jsonIncompleto()).sesiones;
      expect(s.sinLeer, isTrue);
      expect(s.libres, isNull);
      expect(s.ocupacionConocida, isFalse);
      expect(s.resumenListado, 'Sin datos de escritorios');
      expect(s.resumen, 'Sin datos de escritorios');
      expect(s.resumenListado, isNot(contains('0 en uso')));
    });

    test('sin incompleto, la ausencia sigue valiendo lo de siempre', () {
      // Un servidor anterior no manda `incompleto`: no se reinterpreta.
      final s = EstadoAula.fromJson({
        'sesiones': {'limite': 4},
      }).sesiones;
      expect(s.sinLeer, isFalse);
      expect(s.libres, 4);
    });

    test('incompleto pero con las conexiones leídas, se usan', () {
      final s = EstadoAula.fromJson({
        'incompleto': true,
        'faltan': ['servicios'],
        'sesiones': {
          'limite': 2,
          'activas': 1,
          'conexiones': [
            {'conexion': 'PC-Alumno-1', 'activa': true, 'estado': 'live'},
          ],
        },
      }).sesiones;
      expect(s.sinLeer, isFalse);
      expect(s.enUso, 1);
    });

    testWidgets('Escritorios: dice "Sin datos", no "No hay escritorios"', (
      tester,
    ) async {
      await tester.pumpWidget(
        _panel(EstadoAula.fromJson(_jsonIncompleto()), 2),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.text('Sin datos de escritorios'), findsNWidgets(2));
      expect(find.text('No hay escritorios configurados'), findsNothing);
      expect(find.textContaining('0 en uso'), findsNothing);
      expect(
        find.text(
          'Datos incompletos ahora mismo: faltan servicios, escritorios.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Inicio: aviso, escritorios y servicios sin datos', (
      tester,
    ) async {
      final semantica = tester.ensureSemantics();
      await tester.pumpWidget(
        _panel(EstadoAula.fromJson(_jsonIncompleto()), 0),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('aviso-incompleto')), findsOneWidget);
      expect(_etiqueta('Escritorios sin datos'), findsOneWidget);
      expect(find.text('Sin datos de servicios.'), findsOneWidget);
      expect(find.text('Todos responden con normalidad.'), findsNothing);
      expect(find.text('No hay escritorios configurados.'), findsNothing);
      semantica.dispose();
    });

    testWidgets(
      'Sistema: sin servicios por plazo lo dice, y sin aviso normal',
      (tester) async {
        await tester.pumpWidget(
          _panel(EstadoAula.fromJson(_jsonIncompleto()), 1),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.text('El servidor no pudo leer los servicios a tiempo.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('aviso-incompleto')), findsOneWidget);
      },
    );

    testWidgets('una respuesta completa no pinta ningún aviso', (tester) async {
      await tester.pumpWidget(_panel(const EstadoAula(), 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('aviso-incompleto')), findsNothing);
    });
  });
}
