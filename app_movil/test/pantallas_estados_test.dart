import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

const _estado = EstadoAula(
  estado: 'warn',
  estadoTexto: 'Atención',
  mensaje: 'La memoria necesita atención.',
  recursos: Recursos(
    cpu: Porcentaje(porCiento: 42),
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
      descripcion: 'La máquina del laboratorio.',
      evento: 'Encendido.',
    ),
  ],
  sesiones: Sesiones(
    limite: 2,
    conexiones: [
      Conexion(
        conexion: 'PC-Alumno-1',
        activa: true,
        usuario: 'alumno1',
        propietario: 'alumno1',
        puerto: '5902',
        escritorioListo: true,
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Maestro-1',
        puerto: '5903',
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
      que: 'La memoria llegó al 85%',
      consejo: 'Revisa los escritorios.',
      estado: 'abierta',
      componente: 'Servidor',
      servicio: 'ec2',
    ),
  ],
);

Widget _montar(Widget child, {double escala = 1}) => MaterialApp(
  theme: ThemeData.light().copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: ThemeData.light().colorScheme.copyWith(surface: C.surface),
    extensions: const [Tono.claro],
  ),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(escala)),
    child: child,
  ),
);

void main() {
  setUp(() {
    ajustes.servidor = 'https://lab.aulasremotas.net';
    ajustes.token = 'token-de-prueba';
    ajustes.usuario = 'maestro1';
    ajustes.rol = 'maestro';
    ajustes.lambdaUrl = '';
  });

  testWidgets('bienvenida tiene una única acción accesible', (tester) async {
    await tester.pumpWidget(
      _montar(PantallaBienvenida(onContinuar: () async {})),
    );
    expect(find.text('Supervisión\ndel laboratorio'), findsOneWidget);
    final continuar = find.byKey(const Key('bienvenida-continuar'));
    expect(continuar, findsOneWidget);
    expect(tester.getSize(continuar).height, greaterThanOrEqualTo(44));
  });

  testWidgets('acceso valida campos y el ojo dice la acción', (tester) async {
    // Tamaño de teléfono: la pantalla de prueba por defecto (800 x 600) es
    // más baja que el formulario con la cabecera y la ola del prototipo.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_montar(PantallaAcceso(onEntrar: (_, _) async {})));
    await tester.tap(find.byKey(const Key('boton-entrar')));
    await tester.pump();
    expect(find.text('Escribe tu usuario.'), findsOneWidget);
    expect(find.text('Escribe tu contraseña.'), findsOneWidget);
    expect(find.byTooltip('Mostrar la contraseña'), findsOneWidget);
  });

  testWidgets('panel muestra carga y servidor apagado sin datos viejos', (
    tester,
  ) async {
    await tester.pumpWidget(
      _montar(
        PanelNuevo(onSesionCaducada: (_) async {}, cargarAlIniciar: false),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpWidget(
      _montar(
        PanelNuevo(
          key: const ValueKey('apagado'),
          onSesionCaducada: (_) async {},
          cargarAlIniciar: false,
          servidorApagadoInicial: true,
        ),
      ),
    );
    expect(find.text('El servidor está apagado'), findsOneWidget);
    expect(find.text('La memoria necesita atención.'), findsNothing);
  });

  testWidgets('las cinco secciones caben a 320 y 430 con texto 1.3', (
    tester,
  ) async {
    for (final ancho in [320.0, 430.0]) {
      tester.view.physicalSize = Size(ancho, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        _montar(
          PanelNuevo(
            onSesionCaducada: (_) async {},
            datosIniciales: _estado,
            cargarAlIniciar: false,
          ),
          escala: 1.3,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: 'ancho $ancho');
      expect(find.byTooltip('Inicio'), findsOneWidget);
      expect(find.byTooltip('Sistema'), findsOneWidget);
      expect(find.byTooltip('Escritorios'), findsOneWidget);
      expect(find.byTooltip('Actividad'), findsOneWidget);
      expect(find.byTooltip('Avisos'), findsOneWidget);
    }
    addTearDown(tester.view.reset);
  });

  testWidgets('los filtros se desplazan a 320 con texto 1.3 y se tocan a 44', (
    tester,
  ) async {
    final semantica = tester.ensureSemantics();
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _montar(
        PanelNuevo(
          onSesionCaducada: (_) async {},
          datosIniciales: _estado,
          cargarAlIniciar: false,
          tabInicial: 2,
        ),
        escala: 1.3,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    final fila = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    expect(fila, findsOneWidget);
    // Los cuatro filtros no caben en 320 px con texto 1.3: la fila ocupa más
    // que la pantalla y se desplaza en vez de partirse en dos renglones.
    final contenido = tester.getSize(
      find.descendant(of: fila, matching: find.byType(Row)).first,
    );
    expect(contenido.width, greaterThan(320));
    final objetivo = find
        .descendant(of: fila, matching: find.byType(GestureDetector))
        .first;
    expect(tester.getSize(objetivo).height, greaterThanOrEqualTo(44));

    final todos = tester.getSemantics(
      find.descendant(of: fila, matching: find.text('Todos')),
    );
    expect(todos.label, 'Todos');
    expect(todos.flagsCollection.isSelected, isTrue);
    expect(
      tester
          .getSemantics(
            find.descendant(of: fila, matching: find.text('En uso')),
          )
          .flagsCollection
          .isSelected,
      isFalse,
    );
    semantica.dispose();
  });

  testWidgets('filtro vacío explica por qué no hay escritorios', (
    tester,
  ) async {
    await tester.pumpWidget(
      _montar(
        PanelNuevo(
          onSesionCaducada: (_) async {},
          datosIniciales: _estado,
          cargarAlIniciar: false,
          tabInicial: 2,
        ),
      ),
    );
    await tester.tap(find.text('Congelados'));
    await tester.pump();
    expect(find.text('No hay escritorios congelados'), findsOneWidget);
  });

  testWidgets('sin límite no enseña cero escritorios libres', (tester) async {
    const sinLimite = EstadoAula(
      sesiones: Sesiones(
        activasReportadas: 2,
        conexiones: [
          Conexion(
            conexion: 'PC-1',
            activa: true,
            estado: 'live',
            estadoTexto: 'En uso',
          ),
          Conexion(
            conexion: 'PC-2',
            congelado: true,
            estado: 'warn',
            estadoTexto: 'Congelado',
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      _montar(
        PanelNuevo(
          datosIniciales: sinLimite,
          cargarAlIniciar: false,
          tabInicial: 2,
          onSesionCaducada: (_) async {},
        ),
      ),
    );

    expect(find.textContaining('0 libres'), findsNothing);
    expect(find.textContaining('capacidad no informada'), findsOneWidget);
  });

  testWidgets('Inicio: hora en el título, ficha real y botón a Avisos', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final dosAvisos = EstadoAula(
      estado: _estado.estado,
      estadoTexto: _estado.estadoTexto,
      recursos: _estado.recursos,
      servicios: _estado.servicios,
      sesiones: _estado.sesiones,
      alertas: const [
        Alerta(
          tono: 'warn',
          que: 'La memoria llegó al 85%',
          consejo: 'Revisa los escritorios.',
          desdeTexto: 'hace 3 h 30 min',
        ),
        Alerta(tono: 'crit', que: 'MariaDB: caído'),
      ],
    );
    for (final ancho in [320.0, 390.0]) {
      tester.view.physicalSize = Size(ancho, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        _montar(
          PanelNuevo(
            key: ValueKey('inicio$ancho'),
            onSesionCaducada: (_) async {},
            datosIniciales: dosAvisos,
            cargarAlIniciar: false,
          ),
          escala: 1.3,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull, reason: 'ancho $ancho');
      expect(find.text('1 GB de memoria'), findsOneWidget);
      // La hora comparte renglón con el título, no va debajo del cuerpo.
      final hora = tester.getCenter(find.text('hace 3 h 30 min'));
      final titulo = tester.getTopLeft(find.text('La memoria llegó al 85%'));
      final consejo = tester.getTopLeft(find.text('Revisa los escritorios.'));
      expect(hora.dy, lessThan(consejo.dy));
      expect(hora.dx, greaterThan(titulo.dx));
      await tester.scrollUntilVisible(
        find.text('Ver los 2 avisos'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      final boton = find.ancestor(
        of: find.text('Ver los 2 avisos'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      expect(boton, findsOneWidget);
      expect(tester.getSize(boton).height, greaterThanOrEqualTo(44));
    }
    await tester.tap(find.text('Ver los 2 avisos'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Abiertos'), findsWidgets);
  });

  testWidgets('Bienvenida y Cuenta caben a 320 con texto 1.3', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _montar(PantallaBienvenida(onContinuar: () async {}), escala: 1.3),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      _montar(PantallaCuenta(onCerrarSesion: () async {}), escala: 1.3),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Cerrar sesión'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });
}
