import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

const _datos = EstadoAula(
  estado: 'ok',
  estadoTexto: 'Operativo',
  mensaje: 'Todo funciona bien.',
  recursos: Recursos(
    cpu: Porcentaje(porCiento: 25),
    memoria: Memoria(porCiento: 40, usadaMb: 400, totalMb: 1024),
    disco: Disco(porCiento: 35, usadoGb: 10, totalGb: 30),
    arranque: Arranque(texto: '2 h'),
  ),
  servicios: [
    Servicio(nombre: 'Servidor', clave: 'ec2', estado: 'ok'),
    Servicio(nombre: 'Caddy', clave: 'caddy', estado: 'ok'),
    Servicio(nombre: 'Guacamole', clave: 'guacamole', estado: 'ok'),
    Servicio(nombre: 'Guacd', clave: 'guacd', estado: 'ok'),
    Servicio(nombre: 'MariaDB', clave: 'mariadb', estado: 'ok'),
    Servicio(nombre: 'Docker', clave: 'docker', estado: 'ok'),
  ],
  sesiones: Sesiones(
    limite: 6,
    // Con la lista vacia el contenido cabe entero y el arrastre no desplaza
    // nada: sin ScrollUpdateNotification la barra no tiene por que
    // comprimirse, y la prueba estaria midiendo el vacio.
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
        conexion: 'PC-Alumno-2',
        activa: true,
        usuario: 'alumno2',
        propietario: 'alumno2',
        puerto: '5903',
        escritorioListo: true,
        estado: 'live',
        estadoTexto: 'En uso',
      ),
      Conexion(
        conexion: 'PC-Alumno-3',
        puerto: '5904',
        escritorioListo: true,
        estado: 'mute',
        estadoTexto: 'Libre',
      ),
      Conexion(
        conexion: 'PC-Alumno-4',
        puerto: '5905',
        escritorioListo: true,
        estado: 'mute',
        estadoTexto: 'Libre',
      ),
      Conexion(
        conexion: 'PC-Maestro-1',
        puerto: '5906',
        escritorioListo: true,
        estado: 'mute',
        estadoTexto: 'Libre',
      ),
      Conexion(
        conexion: 'PC-Maestro-2',
        puerto: '5907',
        escritorioListo: true,
        estado: 'mute',
        estadoTexto: 'Libre',
      ),
    ],
  ),
);

Widget _app({bool sinAnimaciones = false}) => MaterialApp(
  theme: ThemeData.light().copyWith(extensions: const [Tono.claro]),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(360, 640),
      disableAnimations: sinAnimaciones,
    ),
    child: PanelNuevo(
      datosIniciales: _datos,
      cargarAlIniciar: false,
      onSesionCaducada: (_) async {},
    ),
  ),
);

ScrollUpdateNotification _desplazamiento(BuildContext context, double delta) =>
    ScrollUpdateNotification(
      metrics: FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 1000,
        pixels: 100,
        viewportDimension: 400,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      ),
      context: context,
      scrollDelta: delta,
    );

void main() {
  setUp(() {
    ajustes.usuario = 'maestro1';
    ajustes.rol = 'maestro';
    ajustes.lambdaUrl = '';
  });

  testWidgets('la barra mide 292, baja a 240 y vuelve a 292', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    const barra = Key('barra-secciones');
    expect(tester.getSize(find.byKey(barra)).width, 292);
    // Dos pump por arrastre, y no uno: tester.drag no construye ningun
    // fotograma al soltar, asi que el primer pump es el que aplica el
    // setState y arranca la animacion con la barra todavia a 292. El
    // segundo es el que la deja llegar a su destino. Con un solo pump la
    // prueba medía el ancho de antes y parecía que la barra no reacciona.
    await tester.drag(find.byType(ListView).first, const Offset(0, -120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.getSize(find.byKey(barra)).width, 240);

    await tester.drag(find.byType(ListView).first, const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(tester.getSize(find.byKey(barra)).width, 292);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reinicia el umbral de 12 px al cambiar de dirección', (
    tester,
  ) async {
    await tester.pumpWidget(_app(sinAnimaciones: true));
    await tester.pumpAndSettle();
    final context = tester.element(find.byKey(const Key('contenido-panel')));
    const barra = Key('barra-secciones');

    _desplazamiento(context, 11).dispatch(context);
    await tester.pump();
    expect(tester.getSize(find.byKey(barra)).width, 292);

    _desplazamiento(context, -3).dispatch(context);
    _desplazamiento(context, 11).dispatch(context);
    await tester.pump();
    expect(tester.getSize(find.byKey(barra)).width, 292);

    _desplazamiento(context, 1).dispatch(context);
    await tester.pump();
    expect(tester.getSize(find.byKey(barra)).width, 240);

    _desplazamiento(context, -12).dispatch(context);
    await tester.pump();
    expect(tester.getSize(find.byKey(barra)).width, 292);
  });

  testWidgets('cambiar de sección vuelve a expandir la barra', (tester) async {
    await tester.pumpWidget(_app(sinAnimaciones: true));
    await tester.pumpAndSettle();
    final context = tester.element(find.byKey(const Key('contenido-panel')));
    _desplazamiento(context, 12).dispatch(context);
    await tester.pump();
    expect(tester.getSize(find.byKey(const Key('barra-secciones'))).width, 240);

    await tester.tap(find.byTooltip('Sistema'));
    await tester.pump();
    expect(tester.getSize(find.byKey(const Key('barra-secciones'))).width, 292);
  });
}
