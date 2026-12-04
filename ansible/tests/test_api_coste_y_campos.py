"""
Bloque A2 de la API: coste, paginacion y campos nuevos.

Cubre: campo "bloqueada" y "ultima_sesion" en /sesiones (APP-01, PLI-03),
paginacion y total de /actividad sin leer el fichero entero (API-05), techo de
coste y cache de /estado (API-04), el token de servicio sin escritorios.observar
(API-06) y la accion "controlar" (API-07).

Ninguna prueba toca Docker, systemd ni Guacamole: todo lo externo se sustituye
por dobles y se comprueba que la API los usa como debe.
"""

import http.client
import importlib.util
import inspect
import json
import re
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
API_PATH = ROOT / "roles" / "api" / "files" / "api.py"
TAREAS = ROOT / "roles" / "api" / "tasks" / "main.yml"
TOKEN_SERVICIO = "token-de-servicio-de-prueba"


def cargar_api():
    spec = importlib.util.spec_from_file_location("aula_remota_api_coste", API_PATH)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


def fila(nombre, puerto="5901", cid="1", abiertas="0", desde="NULL",
         quien="NULL", ultima="NULL"):
    return [nombre, puerto, cid, abiertas, desde, quien, ultima]


class SesionesBase(unittest.TestCase):
    """sesiones() con la base, systemd y los puertos sustituidos."""

    def setUp(self):
        self.api = cargar_api()
        self.api.CONEXIONES_USUARIO = {"PC-1": "alumno1", "PC-2": "alumno2"}
        self.api.obtener_ip_privada = lambda: "10.0.0.1"
        self.api.puerto_escucha = lambda *_a, **_k: True
        self.consultas = []
        self.procesos = []
        self.conexiones = [fila("PC-1", "5901", "1"), fila("PC-2", "5902", "2")]
        self.bloqueados = [["0", ""], ["1", "alumno1"]]
        self.api.sql = self.sql_falso
        self.api._correr = self.correr_falso
        self.freezer = {"alumno1": "running", "alumno2": "running"}
        self.systemctl_falla = False

    def sql_falso(self, consulta, timeout=12):
        self.consultas.append(consulta)
        if "u.disabled = 1" in consulta:
            return self.bloqueados
        return self.conexiones

    def correr_falso(self, args, timeout=3):
        self.procesos.append(args)
        if self.systemctl_falla:
            return None
        bloques = []
        for unidad in args[6:]:
            usuario = unidad[len("vncserver-"):-len(".service")]
            bloques.append("Id=%s\nFreezerState=%s\n" % (unidad, self.freezer[usuario]))
        return 0, "\n".join(bloques), ""

    def por_nombre(self):
        return {c["conexion"]: c for c in self.api.sesiones()["conexiones"]}


class BloqueadaYUltimaSesionTest(SesionesBase):
    def test_conexion_cuyo_propietario_esta_deshabilitado_sale_retirada(self):
        pc = self.por_nombre()
        self.assertIs(pc["PC-1"]["bloqueada"], True)
        self.assertEqual(pc["PC-1"]["estado_texto"], "Retirado")
        self.assertEqual(pc["PC-1"]["estado"], "warn")
        self.assertIs(pc["PC-2"]["bloqueada"], False)
        self.assertEqual(pc["PC-2"]["estado_texto"], "Libre")

    def test_una_sola_consulta_de_bloqueadas_por_peticion_y_no_una_por_fila(self):
        self.conexiones = [fila("PC-%d" % n, cid=str(n)) for n in range(1, 30)]
        self.api.CONEXIONES_USUARIO = {"PC-%d" % n: "alumno%d" % n for n in range(1, 30)}
        self.freezer = {"alumno%d" % n: "running" for n in range(1, 30)}
        self.api.sesiones()
        self.assertEqual(sum("u.disabled = 1" in c for c in self.consultas), 1)
        # Y tampoco un systemctl por fila: uno para todos los escritorios.
        self.assertEqual(len(self.procesos), 1)

    def test_en_uso_gana_a_retirado_y_retirado_gana_a_libre_y_a_caido(self):
        self.conexiones = [fila("PC-1", abiertas="1", desde="2026-12-04 10:00:00", quien="alumno1"),
                           fila("PC-2")]
        self.bloqueados = [["0", ""], ["1", "alumno1"], ["1", "alumno2"]]
        pc = self.por_nombre()
        self.assertEqual(pc["PC-1"]["estado_texto"], "En uso")
        self.assertEqual(pc["PC-1"]["estado"], "live")
        self.assertIs(pc["PC-1"]["bloqueada"], True)   # el dato se conserva
        self.assertEqual(pc["PC-2"]["estado_texto"], "Retirado")
        # Retirado tambien gana a "Escritorio caido".
        self.api.puerto_escucha = lambda *_a, **_k: False
        self.assertEqual(self.por_nombre()["PC-2"]["estado_texto"], "Retirado")

    def test_congelado_sigue_por_delante_de_todo(self):
        self.freezer["alumno1"] = "frozen"
        pc = self.por_nombre()
        self.assertEqual(pc["PC-1"]["estado_texto"], "Congelado")
        self.assertIs(pc["PC-1"]["congelado"], True)

    def test_si_la_consulta_de_bloqueadas_falla_el_campo_va_ausente_y_no_false(self):
        self.bloqueados = []
        pc = self.por_nombre()
        self.assertNotIn("bloqueada", pc["PC-1"])
        self.assertNotIn("bloqueada", pc["PC-2"])
        # Y el estado NO dice "Libre". Sin saber si la cuenta esta bloqueada no
        # se puede distinguir un escritorio libre de uno cuyo alumno esta
        # retirado: decir "Libre" seria inventarse el dato que falta, y el
        # maestro no veria el boton de Readmitir donde si hace falta.
        self.assertEqual(pc["PC-1"]["estado_texto"], "Sin datos")
        self.assertEqual(pc["PC-1"]["estado"], "desconocido")
        # Lo demas de la conexion sigue ahi.
        self.assertEqual(pc["PC-1"]["puerto"], "5901")
        self.assertIs(pc["PC-1"]["activa"], False)

    def test_sin_datos_no_pisa_a_congelado_ni_a_en_uso(self):
        """Que no se pueda leer "bloqueada" no borra lo que si se sabe."""
        self.bloqueados = []
        self.freezer["alumno1"] = "frozen"
        self.assertEqual(self.por_nombre()["PC-1"]["estado_texto"], "Congelado")

    def test_una_conexion_sin_propietario_no_esta_bloqueada(self):
        self.conexiones.append(fila("Suelta", "5903", "3"))
        self.assertIs(self.por_nombre()["Suelta"]["bloqueada"], False)

    def test_nadie_bloqueado_es_false_para_todos(self):
        self.bloqueados = [["0", ""]]
        pc = self.por_nombre()
        self.assertIs(pc["PC-1"]["bloqueada"], False)
        self.assertIs(pc["PC-2"]["bloqueada"], False)

    def test_ultima_sesion_sale_con_el_formato_de_desde(self):
        self.conexiones = [fila("PC-1", ultima="2026-12-03 18:30:00"), fila("PC-2")]
        pc = self.por_nombre()
        self.assertEqual(pc["PC-1"]["ultima_sesion"], "2026-12-03 18:30:00")
        self.assertRegex(pc["PC-1"]["ultima_sesion_texto"], r"^hace ")
        self.assertTrue(re.fullmatch(r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d",
                                     pc["PC-1"]["ultima_sesion"]))

    def test_sin_historial_la_ultima_sesion_es_null_nunca_cero_ni_inventada(self):
        pc = self.por_nombre()
        self.assertIsNone(pc["PC-2"]["ultima_sesion"])
        self.assertIsNone(pc["PC-2"]["ultima_sesion_texto"])

    def test_la_consulta_pide_el_maximo_de_end_date_cerrado(self):
        self.api.sesiones()
        principal = self.consultas[0]
        self.assertIn("MAX(h4.end_date)", principal)
        self.assertIn("h4.end_date IS NOT NULL", principal)

    def test_si_systemd_no_contesta_congelado_va_ausente_y_no_false(self):
        self.systemctl_falla = True
        pc = self.por_nombre()
        self.assertNotIn("congelado", pc["PC-1"])
        self.assertNotIn("congelado", pc["PC-2"])

    # --- A1: "no pude leer" no se pinta como "Libre" (mismo fallo que bloqueada)

    def test_si_systemd_no_contesta_el_estado_es_sin_datos_y_no_libre(self):
        self.systemctl_falla = True
        self.bloqueados = [["0", ""]]       # la cuenta SI se leyo: no esta bloqueada
        pc = self.por_nombre()
        for nombre in ("PC-1", "PC-2"):
            self.assertEqual(pc[nombre]["estado_texto"], "Sin datos", nombre)
            self.assertEqual(pc[nombre]["estado"], "desconocido", nombre)
            self.assertNotIn("congelado", pc[nombre])

    def test_si_systemd_no_contesta_lo_que_se_ve_sigue_ganando(self):
        self.systemctl_falla = True
        self.conexiones = [fila("PC-1", abiertas="1", quien="alumno1"), fila("PC-2")]
        self.bloqueados = [["0", ""], ["1", "alumno2"]]
        pc = self.por_nombre()
        self.assertEqual(pc["PC-1"]["estado_texto"], "En uso")
        self.assertEqual(pc["PC-2"]["estado_texto"], "Retirado")

    def test_sin_propietario_no_hay_unidad_que_congelar_y_false_es_la_verdad(self):
        self.systemctl_falla = True
        self.bloqueados = [["0", ""]]
        self.conexiones.append(fila("Suelta", "5903", "3"))
        suelta = self.por_nombre()["Suelta"]
        self.assertIs(suelta["congelado"], False)
        self.assertEqual(suelta["estado_texto"], "Libre")

    def test_estados_congelacion_distingue_fallo_de_nadie_congelado(self):
        api = cargar_api()
        api._correr = lambda *_a, **_k: None
        self.assertIsNone(api.estados_congelacion(["alumno1"]))
        api._correr = lambda *_a, **_k: (1, "", "error")
        self.assertIsNone(api.estados_congelacion(["alumno1"]))
        api._correr = lambda *_a, **_k: (
            0, "Id=vncserver-alumno1.service\nFreezerState=running\n", "")
        self.assertEqual(api.estados_congelacion(["alumno1"]), {"alumno1": False})
        self.assertEqual(api.estados_congelacion([]), {})   # nadie a quien preguntar

    def test_estado_conexion_con_congelado_desconocido(self):
        api = cargar_api()
        self.assertEqual(api._estado_conexion(None, False, False, True),
                         ("Sin datos", "desconocido"))
        self.assertEqual(api._estado_conexion(True, False, False, True),
                         ("Congelado", "warn"))
        self.assertEqual(api._estado_conexion(False, False, False, True),
                         ("Libre", "mute"))

    # --- A6: parseo de bloqueadas sobre la salida CRUDA de MariaDB

    def bloqueadas_con_salida(self, stdout):
        api = cargar_api()
        r = mock.Mock(returncode=0, stdout=stdout, stderr="")
        with mock.patch.object(api.subprocess, "run", return_value=r):
            return api.cuentas_bloqueadas()

    def test_salida_cruda_sin_nadie_bloqueado_es_conjunto_vacio_y_no_el_nombre_0(self):
        self.assertEqual(self.bloqueadas_con_salida("0\t\n"), set())

    def test_salida_cruda_con_bloqueados_trae_solo_sus_nombres(self):
        self.assertEqual(self.bloqueadas_con_salida("0\t\n1\talumno1\n1\talumno2\n"),
                         {"alumno1", "alumno2"})

    def test_salida_cruda_vacia_es_no_se_pudo_leer(self):
        self.assertIsNone(self.bloqueadas_con_salida(""))


class ActividadBase(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.ruta = Path(self.temp.name) / "eventos.jsonl"
        self.api.EVENTOS_RUTA = str(self.ruta)

    def escribir(self, cuantos, desde=0, accion="congelar"):
        with open(self.ruta, "a", encoding="utf-8") as f:
            for n in range(desde, desde + cuantos):
                f.write(json.dumps({"ts": "2026-12-04T10:%02d:%02dZ" % (n // 60 % 60, n % 60),
                                    "quien": "m", "accion": accion,
                                    "objetivo": "alumno%d" % n}) + "\n")


class ActividadPaginadaTest(ActividadBase):
    def test_con_muchos_eventos_respeta_el_limite_y_declara_el_total(self):
        self.escribir(5000)
        r = self.api.actividad(limite=50)
        self.assertEqual(len(r["eventos"]), 50)
        self.assertEqual(r["total"], 5000)
        self.assertTrue(r["hay_mas"])
        # Del mas reciente al mas antiguo.
        self.assertEqual(r["eventos"][0]["objetivo"], "alumno4999")
        self.assertEqual(r["eventos"][-1]["objetivo"], "alumno4950")

    def test_el_cursor_recorre_todo_sin_repetir_ni_saltar(self):
        self.escribir(237)
        vistos, cursor = [], None
        while True:
            r = self.api.actividad(desde=cursor, limite=100)
            vistos += [e["objetivo"] for e in r["eventos"]]
            self.assertEqual(r["total"], 237)
            if not r["hay_mas"]:
                self.assertIsNone(r["siguiente_desde"])
                break
            cursor = r["siguiente_desde"]
        self.assertEqual(vistos, ["alumno%d" % n for n in reversed(range(237))])

    def test_el_total_es_por_tipo_y_no_depende_del_cursor(self):
        self.escribir(30, accion="congelar")                # sesiones
        self.escribir(7, desde=30, accion="expulsar")       # seguridad
        self.escribir(5, desde=37, accion="reconocer")      # sistema
        self.assertEqual(self.api.actividad(tipo="todo")["total"], 42)
        self.assertEqual(self.api.actividad(tipo="sesiones")["total"], 30)
        self.assertEqual(self.api.actividad(tipo="seguridad")["total"], 7)
        self.assertEqual(self.api.actividad(tipo="sistema")["total"], 5)
        pagina = self.api.actividad(tipo="sesiones", limite=10)
        siguiente = self.api.actividad(tipo="sesiones", limite=10,
                                       desde=pagina["siguiente_desde"])
        self.assertEqual(siguiente["total"], 30)
        self.assertEqual(len(siguiente["eventos"]), 10)

    def test_las_lineas_rotas_no_cuentan_ni_rompen_la_pagina(self):
        self.escribir(3)
        with open(self.ruta, "a", encoding="utf-8") as f:
            f.write("{rota\n\n[1,2]\n")
        self.escribir(2, desde=3)
        r = self.api.actividad(limite=10)
        self.assertEqual(r["total"], 5)
        self.assertEqual(len(r["eventos"]), 5)

    def test_una_linea_a_medio_escribir_no_se_cuenta_hasta_que_termina(self):
        self.escribir(2)
        with open(self.ruta, "a", encoding="utf-8") as f:
            f.write('{"ts":"2026-12-04T11:00:00Z","accion":"acce')
        self.assertEqual(self.api.actividad()["total"], 2)
        with open(self.ruta, "a", encoding="utf-8") as f:
            f.write('so","objetivo":"x"}\n')
        self.assertEqual(self.api.actividad()["total"], 3)

    def test_no_se_lee_el_fichero_entero_para_pedir_una_pagina(self):
        self.escribir(20000)
        self.api.actividad(limite=10)   # calienta el conteo de totales
        self.escribir(1, desde=20000)
        llamadas = []
        real = self.api.json.loads
        with mock.patch.object(self.api.json, "loads",
                               side_effect=lambda *a, **k: (llamadas.append(1), real(*a, **k))[1]):
            r = self.api.actividad(limite=10)
        self.assertEqual(len(r["eventos"]), 10)
        self.assertEqual(r["total"], 20001)
        # Una pagina de 10 mas el evento nuevo para el conteo: nada que ver con 20000.
        self.assertLessEqual(len(llamadas), 10 + 1 + 1)

    def test_el_total_es_incremental_cuenta_solo_lo_nuevo(self):
        self.escribir(100)
        self.api.actividad()
        self.escribir(5, desde=100)
        llamadas = []
        real = self.api._evento_de_linea
        with mock.patch.object(self.api, "_evento_de_linea",
                               side_effect=lambda c: (llamadas.append(1), real(c))[1]):
            total = self.api.actividad(limite=1)["total"]
        self.assertEqual(total, 105)
        # 5 lineas nuevas para el conteo y, para la pagina, el renglon vacio
        # del final mas 2 eventos (uno mostrado y uno para saber si hay mas);
        # jamas 105.
        self.assertLessEqual(len(llamadas), 5 + 3)

    def test_si_el_fichero_rota_el_total_se_vuelve_a_contar(self):
        self.escribir(50)
        self.assertEqual(self.api.actividad()["total"], 50)
        self.ruta.unlink()
        self.escribir(3)
        self.assertEqual(self.api.actividad()["total"], 3)

    def test_sin_fichero_el_total_es_cero_y_es_verdad(self):
        r = self.api.actividad()
        self.assertEqual((r["eventos"], r["total"], r["hay_mas"]), ([], 0, False))

    def test_una_escritura_no_espera_a_una_lectura_larga(self):
        self.escribir(300)
        dentro = threading.Event()
        soltar = threading.Event()
        original = self.api._lineas_inversas

        def lenta(*a, **k):
            for n, par in enumerate(original(*a, **k)):
                if n == 3:
                    dentro.set()
                    soltar.wait(10)   # la lectura se queda "a medias"
                yield par

        resultado = {}
        with mock.patch.object(self.api, "_lineas_inversas", lenta):
            lector = threading.Thread(
                target=lambda: resultado.update(r=self.api.actividad(limite=100)))
            lector.start()
            self.assertTrue(dentro.wait(5), "la lectura no llego a empezar")

            escritor = threading.Thread(
                target=lambda: self.api.registrar_evento("m", "congelar", "nuevo"))
            escritor.start()
            escritor.join(timeout=3)
            terminado = not escritor.is_alive()
            soltar.set()
            lector.join(timeout=5)
        self.assertTrue(terminado, "la escritura quedo bloqueada por la lectura")
        self.assertEqual(len(resultado["r"]["eventos"]), 100)
        # El evento escrito durante la lectura esta en el fichero.
        self.assertIn('"nuevo"', self.ruta.read_text(encoding="utf-8"))

    def test_parametros_invalidos_siguen_fallando(self):
        with self.assertRaises(ValueError):
            self.api.actividad(tipo="inventado")
        with self.assertRaises(ValueError):
            self.api.actividad(limite=101)
        with self.assertRaises(ValueError):
            self.api.actividad(desde="2026-12-04T10:00:00Z|no-es-numero")

    def test_el_conteo_no_depende_de_que_las_lineas_empiecen_en_un_bloque(self):
        # Con bloques de 64 KB una linea puede partirse entre dos lecturas.
        self.escribir(2000)
        self.api._BLOQUE_LECTURA = 97   # bloques minusculos: casi todas se parten
        r = self.api.actividad(limite=100)
        self.assertEqual([e["objetivo"] for e in r["eventos"]],
                         ["alumno%d" % n for n in range(1999, 1899, -1)])


class EstadoCosteTest(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.api.CONEXIONES_USUARIO = {"PC-1": "alumno1"}
        self.api.obtener_ip_privada = lambda: "10.0.0.1"
        self.api.puerto_escucha = lambda *_a, **_k: True
        self.api.arranque = lambda: {"segundos": 60, "texto": "1 min"}
        self.api.avisos_pendientes = lambda condiciones, ahora=None: condiciones
        self.api.apagado = lambda: {}
        self.api.sql = lambda c, timeout=12: ([["0", ""]] if "u.disabled = 1" in c
                                              else [["PC-1", "5901", "1", "0", "NULL", "NULL", "NULL"]])
        self.procesos = []
        self.docker_falla = False
        self.api._correr = self.correr_falso

    def correr_falso(self, args, timeout=3):
        self.procesos.append(args)
        if args[0] == "docker":
            if self.docker_falla:
                return None
            salida = "".join("/%s|running||2026-12-04T10:00:00Z\n" % n for n in args[4:])
            return 0, salida, ""
        if args[:2] == ["systemctl", "list-units"]:
            return 0, "vncserver-alumno1.service loaded active running x\n", ""
        if args[:2] == ["systemctl", "show"]:
            return 0, "Id=vncserver-alumno1.service\nFreezerState=running\n", ""
        return None

    def test_los_cuatro_contenedores_se_leen_con_un_solo_proceso(self):
        self.api.servicios()
        docker = [p for p in self.procesos if p[0] == "docker"]
        self.assertEqual(len(docker), 1)
        self.assertEqual(len(docker[0]) - 4, 4)   # los cuatro nombres, un comando

    def test_una_peticion_lanza_cinco_procesos_como_maximo(self):
        self.api.estado_completo()
        # docker inspect + list-units + systemctl show (los dos sql van por
        # docker exec en la realidad y aqui estan sustituidos: cuentan 2 mas).
        self.assertEqual(len(self.procesos), 3)

    def test_dos_peticiones_dentro_de_la_ventana_no_lanzan_el_doble_de_procesos(self):
        primera = self.api.estado_completo()
        tras_primera = len(self.procesos)
        segunda = self.api.estado_completo()
        self.assertEqual(len(self.procesos), tras_primera)
        self.assertFalse(primera["desde_cache"])
        self.assertTrue(segunda["desde_cache"])
        # La respuesta dice de cuando es el dato.
        self.assertEqual(segunda["generado"], primera["generado"])
        self.assertIn("edad_seg", segunda)
        self.assertGreaterEqual(segunda["edad_seg"], 0)

    def test_pasada_la_ventana_se_vuelve_a_medir(self):
        self.api.estado_completo()
        n = len(self.procesos)
        self.api._estado_cache["t"] -= self.api.ESTADO_CACHE_SEG + 1
        otra = self.api.estado_completo()
        self.assertFalse(otra["desde_cache"])
        self.assertEqual(len(self.procesos), 2 * n)

    def test_la_cache_es_corta_y_no_sirve_datos_de_otra_epoca(self):
        self.assertLessEqual(self.api.ESTADO_CACHE_SEG, 5)
        self.assertGreaterEqual(self.api.ESTADO_CACHE_SEG, 2)

    def test_una_accion_invalida_la_cache(self):
        self.api.estado_completo()
        n = len(self.procesos)
        self.api.invalidar_estado()
        self.assertFalse(self.api.estado_completo()["desde_cache"])
        self.assertEqual(len(self.procesos), 2 * n)

    def test_si_calcular_falla_no_se_guarda_ni_se_sirve_un_dato_viejo(self):
        self.api.estado_completo()
        self.api._estado_cache["t"] -= 100   # caduca
        original = self.api.servicios
        self.api.servicios = mock.Mock(side_effect=RuntimeError("fallo"))
        with self.assertRaises(RuntimeError):
            self.api.estado_completo()
        self.api.servicios = original
        recalculado = self.api.estado_completo()
        self.assertFalse(recalculado["desde_cache"])

    def test_peticiones_simultaneas_calculan_una_sola_vez(self):
        resultados = []
        lanzadas = threading.Barrier(6)

        def pedir():
            lanzadas.wait()
            resultados.append(self.api.estado_completo())

        hilos = [threading.Thread(target=pedir) for _ in range(6)]
        for h in hilos:
            h.start()
        for h in hilos:
            h.join(10)
        self.assertEqual(len(resultados), 6)
        self.assertEqual(sum(1 for r in resultados if not r["desde_cache"]), 1)
        self.assertEqual(len([p for p in self.procesos if p[0] == "docker"]), 1)

    def test_docker_que_no_contesta_deja_sin_datos_y_no_dice_no_existe(self):
        self.docker_falla = True
        svc = self.api.servicios()
        contenedores = [s for s in svc if s["clave"] in
                        ("nginx_proxy", "guacamole_web", "guacd", "guacamole_db")]
        self.assertEqual(len(contenedores), 4)
        for s in contenedores:
            self.assertEqual(s["estado_texto"], "Sin datos")
            self.assertNotEqual(s["estado_texto"], "No existe")

    def test_un_contenedor_que_docker_dice_que_no_existe_si_es_no_existe(self):
        def correr(args, timeout=3):
            if args[0] == "docker":
                return 1, "/guacd|running||2026-12-04T10:00:00Z\n", "Error: No such object: guacamole_db"
            return None
        self.api._correr = correr
        e = self.api.estados_contenedores(["guacd", "guacamole_db"])
        self.assertEqual(e["guacd"][1], "Operativo")
        self.assertEqual(e["guacamole_db"][:2], ("crit", "No existe"))

    def test_systemd_que_falla_deja_escritorios_sin_datos_y_no_sin_configurar(self):
        original = self.api._correr
        self.api._correr = lambda args, timeout=3: (None if args[0] == "systemctl"
                                                    else original(args, timeout))
        svc = self.api.servicios()
        vnc = [s for s in svc if s["clave"] == "vnc"][0]
        self.assertEqual(vnc["estado_texto"], "Sin datos")

    def test_recursos_ilegibles_van_ausentes_y_no_en_cero(self):
        with mock.patch("builtins.open", side_effect=OSError("sin /proc")):
            self.assertIsNone(self.api.cpu_por_ciento())
            self.assertEqual(self.api.memoria(), {})
            self.assertEqual(self.api.red(), {})
        # arranque real:
        api = cargar_api()
        with mock.patch("builtins.open", side_effect=OSError("sin /proc")):
            self.assertEqual(api.arranque(), {})
            res = api.recursos()
        self.assertEqual(res["cpu"], {})
        self.assertNotIn("por_ciento", res["cpu"])

    def test_un_recurso_ausente_no_genera_aviso_ni_rompe_las_alertas(self):
        res = {"cpu": {}, "memoria": {}, "disco": {}, "red": {}, "arranque": {}}
        ale = self.api.alertas(res, [], {"limite": 4, "activas": 0})
        self.assertEqual([a["clave"] for a in ale], ["normal"])

    def test_sin_cupo_el_calculo_caro_da_503_en_vez_de_apilar_procesos(self):
        for _ in range(self.api.CUPO_COSTOSO):
            self.assertTrue(self.api._cupo_costoso.acquire(blocking=False))
        with self.assertRaises(self.api.CupoAgotado):
            self.api.estado_completo()
        self.assertEqual(self.procesos, [])
        self.assertIsNone(self.api._estado_cache["valor"])   # el fallo no se cacheo


class EstadoPlazoGlobalTest(unittest.TestCase):
    """API-04 ronda 2: plazo global del calculo del estado."""

    PLAZO = 1.0      # escala reducida del plazo real (ESTADO_PLAZO_SEG = 9)
    LECTURA = 0.4    # escala reducida de TIMEOUT_LECTURA_SEG = 3

    def setUp(self):
        self.api = cargar_api()
        self.api.CONEXIONES_USUARIO = {"PC-1": "alumno1"}
        self.api.obtener_ip_privada = lambda: "10.0.0.1"
        self.api.arranque = lambda: {"segundos": 60, "texto": "1 min"}
        self.api.avisos_pendientes = lambda condiciones, ahora=None: condiciones
        self.api.apagado = lambda: {}
        # Recursos del anfitrion fijos: el estado no puede depender del disco real.
        self.api.cpu_por_ciento = lambda: 10.0
        self.api.memoria = lambda: {"por_ciento": 20.0}
        self.api.disco = lambda: {"por_ciento": 30.0}
        self.api.red = lambda: {}
        self.api.ESTADO_PLAZO_SEG = self.PLAZO
        self.api.TIMEOUT_LECTURA_SEG = self.LECTURA
        self.api.puerto_escucha = lambda *_a, **_k: True
        self.colgado = True
        self.lanzados = []          # (comando, timeout recibido)
        self.api.subprocess.run = self.run_falso

    def run_falso(self, cmd, input=None, capture_output=None, text=None, timeout=None):
        self.lanzados.append((cmd, timeout))
        if self.colgado:
            time.sleep(timeout)      # se cuelga hasta que se le acaba el tope
            raise self.api.subprocess.TimeoutExpired(cmd, timeout)
        if cmd[0] == "docker" and cmd[1] == "inspect":
            salida = "".join("/%s|running||2026-12-04T10:00:00Z\n" % n for n in cmd[4:])
        elif cmd[:2] == ["systemctl", "list-units"]:
            salida = "vncserver-alumno1.service loaded active running x\n"
        elif cmd[:2] == ["systemctl", "show"]:
            salida = "Id=vncserver-alumno1.service\nFreezerState=running\n"
        elif cmd[0] == "docker" and cmd[1] == "exec":
            salida = ("0\t\n" if "u.disabled = 1" in (input or "")
                      else "PC-1\t5901\t1\t0\tNULL\tNULL\tNULL\n")
        else:
            salida = ""
        return mock.Mock(returncode=0, stdout=salida, stderr="")

    def test_con_todas_las_lecturas_colgadas_sale_dentro_del_plazo_y_con_lo_lento_ausente(self):
        t0 = time.monotonic()
        r = self.api.estado_completo()
        gastado = time.monotonic() - t0
        # Sin plazo serian 3 lecturas x LECTURA seguidas (docker, systemctl,
        # sql...) y mas; con plazo, nunca mas que el plazo mas un pequeno margen.
        self.assertLess(gastado, self.PLAZO + 0.35)
        self.assertTrue(r["incompleto"])
        self.assertEqual(r["faltan"], ["servicios", "sesiones"])
        # Ninguna lectura recibio mas tiempo del que quedaba.
        self.assertLessEqual(max(t for _c, t in self.lanzados), self.LECTURA)
        # Lo que no se leyo va "Sin datos", nunca "No existe"/"Sin configurar".
        for s in r["servicios"]:
            if s["clave"] in ("nginx_proxy", "guacamole_web", "guacd", "guacamole_db", "vnc"):
                self.assertEqual(s["estado_texto"], "Sin datos", s["clave"])
        # Las conexiones y las activas NO se inventan (ni 0 ni lista vacia).
        self.assertNotIn("activas", r["sesiones"])
        self.assertNotIn("conexiones", r["sesiones"])
        # Y no se dice "todo funciona bien".
        self.assertNotEqual(r["estado"], "ok")
        self.assertNotIn("Todo funciona bien", r["mensaje"])
        self.assertTrue(all(a["clave"] != "normal" for a in r["alertas"]))

    def test_el_plazo_se_reparte_la_ultima_lectura_recibe_solo_lo_que_queda(self):
        self.api.estado_completo()
        topes = [t for _c, t in self.lanzados]
        self.assertGreater(len(topes), 1)
        self.assertLessEqual(sum(topes), self.PLAZO + 0.05)

    def test_el_plazo_real_deja_margen_bajo_los_12_s_del_cliente(self):
        api = cargar_api()
        self.assertEqual(api.ESTADO_PLAZO_SEG, 9.0)
        self.assertLessEqual(api.ESTADO_PLAZO_SEG, 12 - 2)       # margen para SQLite y red
        self.assertGreaterEqual(api.ESTADO_PLAZO_SEG, api.TIMEOUT_LECTURA_SEG * 2)

    def test_una_respuesta_parcial_por_plazo_no_envenena_la_cache(self):
        parcial = self.api.estado_completo()
        self.assertTrue(parcial["incompleto"])
        self.assertIsNone(self.api._estado_cache["valor"])   # no se guardo como bueno
        # El servidor se recupera: la siguiente peticion mide de nuevo, no
        # hereda los huecos, y ya es una respuesta completa y cacheable.
        self.colgado = False
        buena = self.api.estado_completo()
        self.assertFalse(buena["desde_cache"])
        self.assertNotIn("incompleto", buena)
        self.assertNotIn("faltan", buena)
        self.assertEqual(buena["sesiones"]["activas"], 0)
        self.assertEqual(len(buena["sesiones"]["conexiones"]), 1)
        self.assertTrue(self.api.estado_completo()["desde_cache"])

    def test_quien_espera_el_cerrojo_recibe_el_parcial_y_no_otros_9_s_cada_uno(self):
        resultados = []
        lanzadas = threading.Barrier(4)

        def pedir():
            lanzadas.wait()
            resultados.append(self.api.estado_completo())

        t0 = time.monotonic()
        hilos = [threading.Thread(target=pedir) for _ in range(4)]
        for h in hilos:
            h.start()
        for h in hilos:
            h.join(10)
        gastado = time.monotonic() - t0
        self.assertEqual(len(resultados), 4)
        self.assertTrue(all(r["incompleto"] for r in resultados))
        self.assertEqual(sum(1 for r in resultados if not r["desde_cache"]), 1)
        self.assertLess(gastado, self.PLAZO + 0.5)   # no 4 x PLAZO en cola

    def test_el_parcial_no_se_sirve_a_quien_llega_despues(self):
        self.api.estado_completo()
        self.colgado = False
        siguiente = self.api.estado_completo()
        self.assertFalse(siguiente["desde_cache"])
        self.assertNotIn("incompleto", siguiente)

    def test_una_accion_descarta_tambien_el_parcial(self):
        self.api.estado_completo()
        self.api.invalidar_estado()
        self.assertIsNone(self.api._estado_parcial["valor"])

    def test_el_plazo_no_salta_el_semaforo(self):
        for _ in range(self.api.CUPO_COSTOSO):
            self.assertTrue(self.api._cupo_costoso.acquire(blocking=False))
        with self.assertRaises(self.api.CupoAgotado):
            self.api.estado_completo()
        self.assertEqual(self.lanzados, [])

    def test_el_cupo_se_libera_tras_un_calculo_incompleto(self):
        for _ in range(self.api.CUPO_COSTOSO + 2):
            self.api.invalidar_estado()
            self.api.ESTADO_PLAZO_SEG = 0.2
            self.api.estado_completo()      # si no se liberara, saltaria CupoAgotado

    def test_puerto_sin_tiempo_es_desconocido_y_no_cerrado(self):
        api = cargar_api()
        api._plazo.fin = time.monotonic() - 1
        try:
            self.assertIsNone(api.puerto_escucha(5901))
        finally:
            api._plazo.fin = None
        self.assertEqual(api._estado_conexion(False, False, False, None),
                         ("Sin datos", "desconocido"))

    def test_en_condiciones_normales_no_cambia_nada(self):
        self.colgado = False
        r = self.api.estado_completo()
        self.assertNotIn("incompleto", r)
        self.assertNotIn("faltan", r)
        self.assertEqual(r["estado"], "ok")
        self.assertEqual(r["mensaje"], "Todo funciona bien. No hay nada pendiente por revisar.")
        self.assertEqual(r["sesiones"]["activas"], 0)
        self.assertEqual(r["sesiones"]["conexiones"][0]["escritorio_listo"], True)
        self.assertEqual([s["estado_texto"] for s in r["servicios"]], ["Operativo"] * 6)
        self.assertEqual(r["alertas"][0]["clave"], "normal")
        self.assertFalse(r["desde_cache"])
        # Y el tope de cada lectura sigue siendo el suyo, no uno recortado.
        self.assertTrue(all(t == self.LECTURA for _c, t in self.lanzados
                            if _c[0] == "docker" and _c[1] == "inspect"))


class ServidorBase(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.api.TOKEN = TOKEN_SERVICIO
        self.api._sesiones_api.clear()
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.api.EVENTOS_RUTA = str(Path(self.temp.name) / "eventos.jsonl")
        self.api.CONEXIONES_USUARIO = {"PC-1": "alumno1", "PC-M": "maestro1"}
        self.servidor = self.api.ThreadingHTTPServer(("127.0.0.1", 0), self.api.Handler)
        self.servidor.daemon_threads = True
        self.hilo = threading.Thread(target=self.servidor.serve_forever, daemon=True)
        self.hilo.start()
        self.addCleanup(self.cerrar)

    def cerrar(self):
        self.servidor.shutdown()
        self.servidor.server_close()
        self.hilo.join(timeout=2)

    def pedir(self, metodo, ruta, token):
        con = http.client.HTTPConnection("127.0.0.1", self.servidor.server_address[1], timeout=5)
        con.request(metodo, ruta, headers={"Authorization": "Bearer " + token})
        r = con.getresponse()
        cuerpo = json.loads(r.read().decode("utf-8"))
        con.close()
        return r.status, cuerpo

    def eventos(self):
        ruta = Path(self.api.EVENTOS_RUTA)
        if not ruta.exists():
            return []
        return [json.loads(l) for l in ruta.read_text(encoding="utf-8").splitlines()]

    def token_de(self, usuario, rol):
        return self.api.crear_sesion_temporal({"usuario": usuario, "rol": rol})["token"]


class TokenDeServicioTest(ServidorBase):
    def setUp(self):
        super().setUp()
        self.abiertos = []
        self.api.escritorio = lambda n, h: (self.abiertos.append(n) or {"url": "x"}, None)

    def test_el_token_de_servicio_recibe_403_en_escritorio_y_no_abre_nada(self):
        codigo, cuerpo = self.pedir("GET", "/api/v1/escritorio?conexion=PC-1", TOKEN_SERVICIO)
        self.assertEqual(codigo, 403)
        self.assertEqual(cuerpo["motivo"], "sin_permiso")
        self.assertEqual(self.abiertos, [])

    def test_el_servicio_ya_no_tiene_escritorios_observar(self):
        self.assertNotIn("escritorios.observar", self.api.PERMISOS_SERVICIO)
        self.assertEqual(set(self.api.PERMISOS_SERVICIO),
                         {"infraestructura.consultar", "despliegue.comprobar"})

    def test_la_comprobacion_de_salud_responde_200_sin_url_ni_token(self):
        llamadas = []
        self.api.sql = lambda c, timeout=12: [["7"]]
        self.api.GUAC_PASSWORD = "x"
        self.api.guac_sesion = lambda: (llamadas.append(1) or "TOKEN-SECRETO-DE-GUAC", "mysql")
        codigo, cuerpo = self.pedir("GET", "/api/v1/comprobar-escritorio?conexion=PC-1", TOKEN_SERVICIO)
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo, {"ok": True, "conexion": "PC-1"})
        self.assertEqual(llamadas, [1])   # si hablo con Guacamole: la prueba es real
        self.assertNotIn("TOKEN-SECRETO-DE-GUAC", json.dumps(cuerpo))
        self.assertNotIn("url", cuerpo)

    def test_la_comprobacion_de_salud_no_genera_evento_de_acceso(self):
        self.api.sql = lambda c, timeout=12: [["7"]]
        self.api.GUAC_PASSWORD = "x"
        self.api.guac_sesion = lambda: ("t", "mysql")
        self.pedir("GET", "/api/v1/comprobar-escritorio?conexion=PC-1", TOKEN_SERVICIO)
        self.assertEqual(self.eventos(), [])

    def test_si_guacamole_no_responde_la_comprobacion_da_502(self):
        self.api.sql = lambda c, timeout=12: [["7"]]
        self.api.GUAC_PASSWORD = "x"

        def caida():
            raise OSError("sin guacamole")
        self.api.guac_sesion = caida
        codigo, _ = self.pedir("GET", "/api/v1/comprobar-escritorio?conexion=PC-1", TOKEN_SERVICIO)
        self.assertEqual(codigo, 502)

    def test_nadie_mas_puede_usar_la_ruta_de_comprobacion(self):
        for rol in ("alumno", "maestro"):
            token = self.token_de("u1", rol)
            codigo, _ = self.pedir("GET", "/api/v1/comprobar-escritorio?conexion=PC-1", token)
            self.assertEqual(codigo, 403, rol)

    def test_el_servicio_no_alcanza_acciones_ni_actividad(self):
        for metodo, ruta in (("GET", "/api/v1/actividad"),
                             ("POST", "/api/v1/expulsar?usuario=alumno1"),
                             ("POST", "/api/v1/readmitir?usuario=alumno1")):
            self.assertEqual(self.pedir(metodo, ruta, TOKEN_SERVICIO)[0], 403, ruta)

    def test_el_despliegue_usa_la_comprobacion_y_no_abre_escritorios_con_el_token(self):
        texto = TAREAS.read_text(encoding="utf-8")
        self.assertIn("/api/v1/comprobar-escritorio", texto)
        # La unica llamada a /api/v1/escritorio con el token es la que exige 403.
        bloques = re.split(r"\n- name: ", texto)
        usan = [b for b in bloques if "/api/v1/escritorio?" in b]
        self.assertEqual(len(usan), 1)
        self.assertIn("status_code: 403", usan[0])


class AccionControlarTest(ServidorBase):
    def setUp(self):
        super().setUp()
        self.api.escritorio = lambda n, h: ({"url": "x"}, None)
        # GET /escritorio revalida la cuenta en vivo: la base esta sustituida.
        self.api.estado_cuenta_guacamole = lambda usuario: "habilitada"

    def accion(self, nombre, identidad):
        return self.api.accion_de_conexion(nombre, identidad)

    def test_el_maestro_que_abre_el_escritorio_de_un_alumno_deja_controlar(self):
        maestro = {"usuario": "maestro1", "rol": "maestro", "origen": "sesion"}
        self.assertEqual(self.accion("PC-1", maestro), "controlar")

    def test_un_administrador_jwt_que_abre_un_escritorio_ajeno_deja_controlar(self):
        admin = {"usuario": "admin@uteq.edu.mx", "rol": "admin", "origen": "jwt",
                 "permisos": ["escritorios.observar"]}
        self.assertEqual(self.accion("PC-1", admin), "controlar")

    def test_cada_quien_entrando_a_su_escritorio_sigue_siendo_acceso(self):
        alumno = {"usuario": "alumno1", "rol": "alumno", "origen": "sesion"}
        maestro = {"usuario": "maestro1", "rol": "maestro", "origen": "sesion"}
        self.assertEqual(self.accion("PC-1", alumno), "acceso")
        self.assertEqual(self.accion("PC-M", maestro), "acceso")

    def test_la_conexion_de_solo_lectura_sigue_siendo_observar(self):
        maestro = {"usuario": "maestro1", "rol": "maestro", "origen": "sesion"}
        self.assertEqual(self.accion("PC-1 (observar)", maestro), "observar")

    def test_sin_identidad_o_sin_propietario_conocido_no_se_afirma_control(self):
        maestro = {"usuario": "maestro1", "rol": "maestro", "origen": "sesion"}
        self.assertEqual(self.accion("PC-1", None), "acceso")
        self.assertEqual(self.accion("Otra", maestro), "acceso")

    def test_por_http_queda_registrado_controlar_y_clasificado_como_sesiones(self):
        token = self.token_de("maestro1", "maestro")
        codigo, _ = self.pedir("GET", "/api/v1/escritorio?conexion=PC-1", token)
        self.assertEqual(codigo, 200)
        (evento,) = self.eventos()
        self.assertEqual((evento["accion"], evento["quien"], evento["objetivo"]),
                         ("controlar", "maestro1", "PC-1"))
        self.assertEqual(self.api._tipo_evento(evento), "sesiones")

    def test_el_codigo_muerto_identificado_ya_no_existe(self):
        self.assertFalse(hasattr(self.api.Handler, "_autorizado"))
        self.assertNotIn("nombre_conexion",
                         inspect.signature(self.api.sesiones_activas_de).parameters)
        self.assertFalse(hasattr(self.api, "estado_contenedor"))


if __name__ == "__main__":
    unittest.main()

class InvalidarNoEsperaAlCalculoTest(unittest.TestCase):
    """A7: un POST que termina no se queda detras de un calculo de /estado."""

    def setUp(self):
        self.api = cargar_api()
        self.dentro = threading.Event()
        self.soltar = threading.Event()
        self.versiones = []

        def calculo():
            self.dentro.set()
            self.soltar.wait(10)
            return {"v": len(self.versiones) + 1}
        self.api._estado_calculado = calculo
        self.addCleanup(self.soltar.set)

    def lanzar_calculo(self):
        salida = []
        h = threading.Thread(target=lambda: salida.append(self.api.estado_completo()),
                             daemon=True)
        h.start()
        self.assertTrue(self.dentro.wait(5))
        return h, salida

    def test_invalidar_vuelve_enseguida_aunque_haya_un_calculo_en_curso(self):
        h, _ = self.lanzar_calculo()
        t = threading.Thread(target=self.api.invalidar_estado, daemon=True)
        t.start()
        t.join(1.0)
        terminado = not t.is_alive()
        self.soltar.set()
        h.join(5)
        self.assertTrue(terminado, "invalidar_estado() quedo esperando al calculo de /estado")

    def test_un_calculo_en_curso_no_guarda_lo_que_una_accion_acaba_de_invalidar(self):
        h, salida = self.lanzar_calculo()
        self.api.invalidar_estado()          # la accion termina mientras se calcula
        self.soltar.set()
        h.join(5)
        self.assertEqual(len(salida), 1)     # quien lo pidio recibe su respuesta
        self.assertIsNone(self.api._estado_cache["valor"])
        siguiente = self.api.estado_completo()
        self.assertFalse(siguiente["desde_cache"])   # y la siguiente SI recalcula
