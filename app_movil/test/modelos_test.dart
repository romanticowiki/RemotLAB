import 'package:flutter_test/flutter_test.dart';

import 'package:aula_remota/modelos.dart';

void main() {
  group('EstadoAula', () {
    test('parsea la respuesta completa sin contradecir las sesiones', () {
      final estado = EstadoAula.fromJson({
        'generado': 1764500000,
        'estado': 'warn',
        'estado_texto': 'Atención',
        'mensaje': 'Revisa la memoria.',
        'recursos': {
          'cpu': {'por_ciento': 63},
          'memoria': {
            'por_ciento': 85,
            'usada_mb': 871,
            'total_mb': 1024,
            'swap_usada_mb': 12,
            'swap_total_mb': 256,
          },
          'disco': {'por_ciento': 41, 'usado_gb': 12.3, 'total_gb': 30},
          'red': {'entrada_mb': 7.5, 'salida_mb': 2.5},
          'arranque': {'segundos': 8040, 'texto': '2 h 14 min'},
        },
        'servicios': [
          {
            'nombre': 'Servidor',
            'clave': 'ec2',
            'descripcion': 'La máquina del laboratorio.',
            'estado': 'ok',
            'estado_texto': 'Operativo',
            'direccion': '10.0.77.58',
            'puerto': '10.0.77.58',
            'uptime': '2 h 14 min',
            'evento': 'Encendido.',
          },
        ],
        'sesiones': {
          'limite': 4,
          // Este valor deliberadamente no coincide: los derivados deben salir
          // de las conexiones, que son el único origen de verdad en la app.
          'activas': 99,
          'conexiones': [
            {
              'conexion': 'PC-Alumno-1',
              'id': '3',
              'puerto': '5902',
              'activa': true,
              'usuario': 'alumno1',
              'propietario': 'alumno1',
              'congelado': false,
              'escritorio_listo': true,
              'desde': '2026-11-30 17:05:11',
              'desde_texto': 'hace 47 min',
              'estado_texto': 'En uso',
              'estado': 'live',
            },
            {
              'conexion': 'PC-Maestro-1',
              'congelado': true,
              'propietario': 'maestro1',
              'estado_texto': 'Congelado',
              'estado': 'warn',
            },
          ],
        },
        'alertas': [
          {
            'id': 7,
            'nivel': 'alta',
            'tono': 'warn',
            'que': 'La memoria llegó al 85%',
            'consejo': 'Revisa los escritorios.',
            'estado': 'abierta',
            'componente': 'Servidor',
            'servicio': 'ec2',
          },
        ],
      });

      expect(
        estado.generado,
        DateTime.fromMillisecondsSinceEpoch(1764500000000),
      );
      expect(estado.recursos.cpu.porCiento, 63);
      expect(estado.recursos.memoria.usadaMb, 871);
      expect(estado.recursos.disco.usadoGb, 12.3);
      expect(estado.recursos.red.entradaMb, 7.5);
      expect(estado.recursos.arranque.texto, '2 h 14 min');
      expect(estado.servicios.single.direccion, '10.0.77.58');
      expect(estado.alertas.single.servicio, 'ec2');
      expect(estado.sesiones.enUso, 1);
      expect(estado.sesiones.congelados, 1);
      expect(estado.sesiones.ocupados, 2);
      expect(estado.sesiones.libres, 2);
      expect(estado.sesiones.resumen, '1 en uso · 1 congelado · 2 libres');
    });

    test('tolera claves ausentes, null y tipos inesperados', () {
      final entradas = <Object?>[
        null,
        'no es un mapa',
        const [],
        {
          'generado': 'desconocido',
          'estado': 7,
          'recursos': {
            'cpu': {'por_ciento': 'mucho'},
            'memoria': null,
            'disco': [],
            'red': true,
            'arranque': {'segundos': false, 'texto': 12},
          },
          'servicios': [
            null,
            3,
            {'puerto': false},
          ],
          'sesiones': {
            'limite': '4',
            'activas': '2',
            'conexiones': [
              {'activa': 'true', 'congelado': 0, 'puerto': 5902},
              'rota',
            ],
          },
          'alertas': 'ninguna',
        },
      ];

      for (final entrada in entradas) {
        final estado = EstadoAula.fromJson(entrada);
        expect(estado.estado, isNotEmpty);
        expect(estado.recursos.cpu.porCiento, anyOf(isNull, isA<double>()));
        if (estado.sesiones.limite == 0) {
          expect(estado.sesiones.libres, isNull);
        } else {
          expect(estado.sesiones.libres, greaterThanOrEqualTo(0));
        }
      }

      final convertido = EstadoAula.fromJson(entradas.last);
      expect(convertido.sesiones.limite, 4);
      expect(convertido.sesiones.enUso, 1);
      expect(convertido.sesiones.conexiones.single.puerto, '5902');
    });

    test('una marca de tiempo fuera de rango no tira el parseo', () {
      for (final g in <Object>[1e16, 1e30, 1e300]) {
        final estado = EstadoAula.fromJson({'generado': g, 'estado': 'ok'});
        expect(estado.generado, isNull);
        expect(estado.estado, 'ok');
      }
    });
  });

  group('Actividad', () {
    test('parsea eventos y pagina aunque la respuesta venga incompleta', () {
      final actividad = Actividad.fromJson({
        'actividad': [
          {
            'ts': '2026-11-30T17:10:00Z',
            'quien': 'maestro1',
            'accion': 'congelar',
            'objetivo': 'PC-Alumno-1',
            'motivo': 'Examen',
            'tipo': 'sesiones',
          },
          null,
          'evento roto',
        ],
        'siguiente_desde': 'cursor-2',
      });

      expect(actividad.eventos, hasLength(1));
      expect(actividad.eventos.single.quien, 'maestro1');
      expect(actividad.eventos.single.ts, DateTime.utc(2026, 11, 30, 17, 10));
      expect(actividad.siguiente, 'cursor-2');

      expect(Actividad.fromJson(null).eventos, isEmpty);
      expect(Actividad.fromJson({'eventos': 9}).eventos, isEmpty);
    });
  });

  group('derivados', () {
    test('usa los umbrales exactos para porcentajes', () {
      expect(tonoPorcentaje(-1), TonoMedidor.sinDato);
      expect(tonoPorcentaje(null), TonoMedidor.sinDato);
      expect(tonoPorcentaje(0), TonoMedidor.ok);
      expect(tonoPorcentaje(79.9), TonoMedidor.ok);
      expect(tonoPorcentaje(80), TonoMedidor.warn);
      expect(tonoPorcentaje(91.9), TonoMedidor.warn);
      expect(tonoPorcentaje(92), TonoMedidor.crit);
      expect(tonoPorcentaje(150), TonoMedidor.crit);
    });

    test('activas reportadas evita declarar libres escritorios omitidos', () {
      const sesiones = Sesiones(limite: 4, activasReportadas: 2);
      expect(sesiones.ocupados, 2);
      expect(sesiones.enUso, 2);
      expect(sesiones.libres, 2);
    });

    test('sin límite no inventa cero escritorios libres', () {
      final sesiones = Sesiones.fromJson({'activas': 2});

      expect(sesiones.ocupados, 2);
      expect(sesiones.libres, isNull);
      expect(tonoEscritorios(sesiones.libres), TonoMedidor.sinDato);
      expect(sesiones.resumen, isNot(contains('0 libres')));
      expect(sesiones.resumen, contains('capacidad no informada'));
    });

    test('avisa con un escritorio libre y es crítico con cero', () {
      expect(tonoEscritorios(null), TonoMedidor.sinDato);
      expect(tonoEscritorios(3), TonoMedidor.ok);
      expect(tonoEscritorios(1), TonoMedidor.warn);
      expect(tonoEscritorios(0), TonoMedidor.crit);
      expect(tonoEscritorios(-1), TonoMedidor.crit);
    });

    test('pluraliza el resumen sin repetir ni contradecir cifras', () {
      expect(
        Sesiones(limite: 1, conexiones: const []).resumen,
        '0 en uso · 0 congelados · 1 libre',
      );
      expect(
        Sesiones(
          limite: 3,
          conexiones: const [Conexion(activa: true), Conexion(congelado: true)],
        ).resumen,
        '1 en uso · 1 congelado · 1 libre',
      );
    });
  });
}
