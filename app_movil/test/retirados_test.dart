// Un escritorio retirado no es un escritorio libre. Cada conexión tiene un
// único dueño y Retirar deshabilita su cuenta: mientras esté retirado nadie
// puede usarlo. El resumen, el filtro "Libres" y la fila tienen que decir lo
// mismo, y si Retirar falla a medias (cuenta bloqueada, sesión abierta) la fila
// no puede ocultar que el alumno sigue dentro.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

import 'ayudas_supabase.dart';

Map<String, Object?> _c(
  String nombre, {
  bool activa = false,
  bool bloqueada = false,
}) => {
  'conexion': nombre,
  'id': nombre,
  'puerto': '5902',
  'activa': activa,
  'usuario': activa ? 'alumno-$nombre' : null,
  'propietario': 'alumno-$nombre',
  'escritorio_listo': true,
  'estado': activa ? 'live' : 'off',
  'estado_texto': activa ? 'En uso' : 'Libre',
  'bloqueada': bloqueada,
};

EstadoAula _estado(List<Map<String, Object?>> conexiones, {int limite = 3}) =>
    EstadoAula.fromJson({
      'estado': 'ok',
      'estado_texto': 'Todo en orden',
      'mensaje': 'Sin novedades.',
      'sesiones': {
        'limite': limite,
        'activas': conexiones.where((c) => c['activa'] == true).length,
        'conexiones': conexiones,
      },
    });

Sesiones _sesiones(List<Map<String, Object?>> c, {int limite = 3}) =>
    _estado(c, limite: limite).sesiones;

Widget _panel(EstadoAula datos) => MaterialApp(
  theme: temaAulaRemota(false),
  home: PanelNuevo(
    api: Api(
      'https://lab.pruebas.local',
      'jwt',
      tokenActual: () => ajustes.token,
    ),
    cargarAlIniciar: false,
    datosIniciales: datos,
    tabInicial: 2,
    onSesionCaducada: (_) async {},
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://lab.pruebas.local';
    ajustes.token = 'jwt';
    ajustes.usuario = '2023371230';
    ajustes.refrescoSeg = 3600;
    ajustes.sesionVence = null;
    proveedorSesion = null;
    sesionAdminSupabase();
  });

  group('Retirado sin sesión', () {
    final conRetirado = [
      _c('PC-1'),
      _c('PC-2', bloqueada: true),
      _c('PC-3', activa: true),
    ];

    test('no cuenta como libre ni se suma a libres', () {
      final s = _sesiones(conRetirado);
      expect(s.conexiones[1].libre, isFalse);
      expect(s.libresListados, 1, reason: 'solo PC-1 está libre');
      // limite 3 - ocupados 1 (PC-3) - retirado fuera de ocupados 1 = 1
      expect(s.libres, 1);
      expect(s.retirados, 1);
    });

    test('el resumen lo nombra', () {
      final s = _sesiones(conRetirado);
      expect(s.resumen, '1 en uso · 0 congelados · 1 libre · 1 retirado');
      expect(
        s.resumenListado,
        '1 en uso · 0 congelados · 1 libre · 1 retirado',
      );
    });

    test('plural', () {
      final s = _sesiones([
        _c('PC-1', bloqueada: true),
        _c('PC-2', bloqueada: true),
        _c('PC-3', bloqueada: true),
      ]);
      expect(s.resumenListado, endsWith(' · 3 retirados'));
      expect(s.resumen, endsWith(' · 3 retirados'));
      expect(s.libres, 0);
    });

    testWidgets('el filtro Libres no lo lista; Todos sí, como Retirado', (
      tester,
    ) async {
      await tester.pumpWidget(_panel(_estado(conRetirado)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('PC-2'), findsOneWidget);
      expect(find.text('Retirado'), findsOneWidget);

      await tester.tap(find.text('Libres').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('PC-1'), findsOneWidget);
      expect(find.text('PC-2'), findsNothing);
      expect(find.text('Retirado'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Sin retirados el texto no cambia', () {
    test('resumen y resumenListado, byte a byte', () {
      final s = _sesiones([
        _c('PC-1'),
        _c('PC-2', activa: true),
        _c('PC-3', activa: true),
      ]);
      expect(s.retirados, 0);
      expect(s.resumen, '2 en uso · 0 congelados · 1 libre');
      expect(s.resumenListado, '2 en uso · 0 congelados · 1 libre');
      expect(
        _sesiones([_c('PC-1'), _c('PC-2')], limite: 4).resumenListado,
        '0 en uso · 0 congelados · 2 libres',
      );
      expect(
        _sesiones([_c('PC-1'), _c('PC-2')], limite: 0).resumenListado,
        '0 en uso · 0 congelados · capacidad no informada',
      );
    });
  });

  group('Retirado con la sesión todavía abierta', () {
    final medias = [
      _c('PC-1'),
      _c('PC-2', activa: true, bloqueada: true),
      _c('PC-3'),
    ];

    test('sigue en uso y no se descuenta dos veces de libres', () {
      final s = _sesiones(medias);
      expect(s.enUso, 1);
      expect(s.ocupados, 1);
      expect(s.retirados, 1);
      expect(s.retiradosFueraDeOcupados, 0);
      // limite 3 - ocupados 1 = 2 (PC-1 y PC-3). Restar el retirado otra vez
      // daría 1.
      expect(s.libres, 2);
      expect(s.libresListados, 2);
      expect(
        s.resumenListado,
        '1 en uso · 0 congelados · 2 libres · 1 retirado',
      );
    });

    testWidgets('la fila dice Retirado y en uso', (tester) async {
      await tester.pumpWidget(_panel(_estado(medias)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Retirado · en uso'), findsOneWidget);
      expect(find.text('Retirado'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
