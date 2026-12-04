// Tarjeta "Próximo apagado": solo existe si la API confirma que el apagado va
// a ocurrir. Sin dato, o con el apagado desactivado, no se dibuja nada.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:aula_remota/main.dart' show temaAulaRemota;
import 'package:aula_remota/modelos.dart';
import 'package:aula_remota/nucleo.dart';
import 'package:aula_remota/pantallas.dart';

const _bloque = <String, dynamic>{
  'activo': true,
  'hora': '22:30',
  'inactividad_min': 40,
  'faltan_seg': 17280,
};

Widget _inicio(EstadoAula datos, {double escala = 1}) => MaterialApp(
  theme: temaAulaRemota(false),
  builder: (c, h) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(escala)),
    child: h!,
  ),
  home: PanelNuevo(
    api: Api('https://x.test', 't'),
    datosIniciales: datos,
    cargarAlIniciar: false,
    onSesionCaducada: (_) async {},
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ajustes.servidor = 'https://x.test';
    ajustes.token = 't';
    ajustes.usuario = 'admin';
    ajustes.rol = 'maestro';
  });

  group('ApagadoPrevisto.fromJson', () {
    test('lee el bloque completo y formatea el tiempo que falta', () {
      final a = ApagadoPrevisto.fromJson(_bloque)!;
      expect(a.hora, '22:30');
      expect(a.inactividadMin, 40);
      expect(a.faltaTexto, '4 h 48 min');
    });

    test('formatea horas exactas, minutos sueltos y menos de un minuto', () {
      String f(int seg) => ApagadoPrevisto(
        hora: '22:30',
        inactividadMin: 40,
        faltanSeg: seg,
      ).faltaTexto;
      expect(f(7200), '2 h');
      expect(f(35 * 60 + 59), '35 min');
      expect(f(59), 'menos de 1 min');
    });

    test('sin bloque, desactivado o incompleto no hay modelo', () {
      for (final malo in <Object?>[
        null,
        'texto',
        42,
        <Object>[],
        <String, dynamic>{},
        {..._bloque, 'activo': false},
        {..._bloque, 'activo': 'true'},
        {..._bloque, 'activo': null},
        {..._bloque, 'hora': null},
        {..._bloque, 'hora': '  '},
        {..._bloque, 'inactividad_min': null},
        {..._bloque, 'inactividad_min': 0},
        {..._bloque, 'faltan_seg': 'pronto'},
        {..._bloque, 'faltan_seg': -5},
      ]) {
        expect(ApagadoPrevisto.fromJson(malo), isNull, reason: '$malo');
      }
    });

    test('EstadoAula sin el bloque (servidor antiguo) no lo inventa', () {
      expect(EstadoAula.fromJson({'estado': 'ok'}).apagado, isNull);
      expect(
        EstadoAula.fromJson({'estado': 'ok', 'apagado': _bloque}).apagado,
        isNotNull,
      );
    });
  });

  group('Inicio', () {
    testWidgets('dibuja la tarjeta con la hora y el tiempo que falta', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _inicio(EstadoAula(apagado: ApagadoPrevisto.fromJson(_bloque))),
      );

      expect(find.text('Próximo apagado'), findsOneWidget);
      expect(find.text('22:30'), findsOneWidget);
      expect(find.text('en 4 h 48 min'), findsOneWidget);
      expect(find.text('O antes, tras 40 minutos sin uso.'), findsOneWidget);
    });

    testWidgets('sin dato o desactivado la tarjeta no existe', (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      for (final json in <Object?>[
        null,
        {..._bloque, 'activo': false},
      ]) {
        await tester.pumpWidget(
          _inicio(EstadoAula(apagado: ApagadoPrevisto.fromJson(json))),
        );
        expect(find.text('Próximo apagado'), findsNothing);
        expect(find.textContaining('minutos sin uso'), findsNothing);
      }
    });

    testWidgets('a 320 px con texto al 130 % no se desborda', (tester) async {
      tester.view.physicalSize = const Size(320, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _inicio(
          EstadoAula(apagado: ApagadoPrevisto.fromJson(_bloque)),
          escala: 1.3,
        ),
      );

      expect(find.text('Próximo apagado'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
