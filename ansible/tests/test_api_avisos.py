"""Historial persistente de avisos: maquina de estados, SQLite y ruta de reconocer."""

import contextlib
import hashlib
import http.client
import importlib.util
import io
import json
import sqlite3
import tempfile
import threading
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
API_PATH = ROOT / "roles" / "api" / "files" / "api.py"


def cargar_api():
    spec = importlib.util.spec_from_file_location("aula_remota_api_avisos", API_PATH)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


def res(ram=40, cpu=10, disco=30):
    return {"memoria": {"por_ciento": ram}, "cpu": {"por_ciento": cpu},
            "disco": {"por_ciento": disco}}


SES = {"limite": 10, "activas": 2}


class BaseAvisos(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.api.AVISOS_DB = str(Path(self.tmp.name) / "avisos.db")
        self.api.EVENTOS_RUTA = str(Path(self.tmp.name) / "eventos.jsonl")

    def sync(self, ahora, r=None, svc=(), ses=SES):
        cond = self.api.alertas(r or res(), list(svc), ses)
        return self.api.avisos_pendientes(cond, ahora=ahora)

    def filas(self):
        con = sqlite3.connect(self.api.AVISOS_DB)
        try:
            return con.execute(
                "SELECT id, clave, estado, tono, desde, hasta FROM avisos "
                "ORDER BY id").fetchall()
        finally:
            con.close()

    def eventos(self):
        try:
            lineas = Path(self.api.EVENTOS_RUTA).read_text(encoding="utf-8")
        except FileNotFoundError:
            return []
        return [json.loads(l) for l in lineas.splitlines()]


class NivelesTest(BaseAvisos):
    def test_cuatro_niveles_y_solo_atencion_y_critico_son_incidencias(self):
        crit = self.api.alertas(res(ram=95), [], SES)[0]
        warn = self.api.alertas(res(ram=85), [], SES)[0]
        info = self.api.alertas(res(), [], {"limite": 10, "activas": 9})[0]
        normal = self.api.alertas(res(), [], SES)[0]
        self.assertEqual([a["tono"] for a in (crit, warn, info, normal)],
                         ["crit", "warn", "mute", "ok"])
        self.assertEqual([a["estado"] for a in (crit, warn, info, normal)],
                         ["abierta", "abierta", "informativa", "informativa"])

    def test_la_clave_es_la_condicion_y_no_el_texto(self):
        a = self.api.alertas(res(ram=85), [], SES)[0]
        b = self.api.alertas(res(ram=97), [], SES)[0]
        self.assertNotEqual(a["que"], b["que"])
        self.assertEqual(a["clave"], b["clave"])
        self.assertEqual(a["clave"], "memoria")
        svc = [{"nombre": "MariaDB", "clave": "guacamole_db", "estado": "crit",
                "estado_texto": "Caido"}]
        claves = {x["clave"] for x in self.api.alertas(res(95, 95, 95), svc,
                                                        {"limite": 4, "activas": 4})}
        self.assertEqual(claves, {"memoria", "cpu", "disco",
                                  "servicio:guacamole_db", "escritorios"})


class CicloDeVidaTest(BaseAvisos):
    def test_condicion_nueva_crea_un_aviso_abierto(self):
        out = self.sync(1000, res(ram=85))
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0]["estado"], "abierta")
        self.assertEqual(out[0]["desde"], 1000)
        self.assertIsNone(out[0]["hasta"])
        self.assertIsInstance(out[0]["id"], int)
        self.assertEqual(len(self.filas()), 1)

    def test_condicion_que_persiste_no_duplica_y_conserva_el_inicio(self):
        primero = self.sync(1000, res(ram=85))[0]
        for i, ram in enumerate((86, 87, 90, 84, 83), start=1):
            out = self.sync(1000 + 60 * i, res(ram=ram))
            self.assertEqual(out[0]["id"], primero["id"])
            self.assertEqual(out[0]["desde"], 1000)
            # La respuesta en vivo lleva el texto de AHORA.
            self.assertIn("%d%%" % ram, out[0]["que"])
        self.assertEqual(len(self.filas()), 1)

    def test_condicion_que_desaparece_se_resuelve_con_su_fin(self):
        self.sync(1000, res(ram=85))
        out = self.sync(1300, res())
        self.assertEqual([a["tono"] for a in out], ["ok"])
        self.assertEqual(self.filas(),
                         [(1, "memoria", "resuelta", "warn", 1000, 1300)])

    def test_si_vuelve_a_ocurrir_es_un_aviso_nuevo(self):
        self.sync(1000, res(ram=85))
        self.sync(1100, res())
        out = self.sync(1200, res(ram=85))
        self.assertEqual(out[0]["id"], 2)
        self.assertEqual(out[0]["desde"], 1200)
        self.assertEqual([f[2] for f in self.filas()], ["resuelta", "abierta"])

    def test_informativos_y_normal_no_se_guardan(self):
        out = self.sync(1000, res(), ses={"limite": 10, "activas": 9})
        self.assertEqual(out[0]["tono"], "mute")
        self.assertEqual(out[0]["estado"], "informativa")
        self.assertNotIn("id", out[0])
        self.sync(1010)
        self.assertEqual(self.filas(), [])

    def test_los_informativos_acompanan_a_las_incidencias(self):
        out = self.sync(1000, res(ram=85), ses={"limite": 10, "activas": 9})
        self.assertEqual({a["tono"] for a in out}, {"warn", "mute"})

    def test_reconocida_sigue_reconocida_mientras_la_condicion_sigue(self):
        aviso = self.sync(1000, res(ram=85))[0]
        datos, fallo = self.api.reconocer_aviso("maestro1", aviso["id"], ahora=1010)
        self.assertIsNone(fallo)
        out = self.sync(1100, res(ram=88))[0]
        self.assertEqual(out["estado"], "reconocida")
        self.assertEqual(out["desde"], 1000)
        self.assertEqual(out["reconocida_por"], "maestro1")

    def test_reconocida_que_empeora_vuelve_a_abierta(self):
        aviso = self.sync(1000, res(ram=85))[0]
        self.api.reconocer_aviso("maestro1", aviso["id"], ahora=1010)
        out = self.sync(1100, res(ram=95))[0]
        self.assertEqual(out["estado"], "abierta")
        self.assertEqual(out["tono"], "crit")
        self.assertIsNone(out["reconocida_por"])
        self.assertEqual(out["id"], aviso["id"])
        self.assertEqual(out["desde"], 1000)

    def test_reconocida_que_mejora_sigue_reconocida(self):
        aviso = self.sync(1000, res(ram=95))[0]
        self.api.reconocer_aviso("maestro1", aviso["id"], ahora=1010)
        out = self.sync(1100, res(ram=85))[0]
        self.assertEqual(out["estado"], "reconocida")
        self.assertEqual(out["tono"], "warn")

    def test_abierta_que_empeora_sigue_abierta_y_actualiza_la_gravedad(self):
        self.sync(1000, res(ram=85))
        out = self.sync(1100, res(ram=95))[0]
        self.assertEqual((out["estado"], out["tono"]), ("abierta", "crit"))
        self.assertEqual(len(self.filas()), 1)

    def test_el_indice_unico_impide_dos_pendientes_de_la_misma_condicion(self):
        self.sync(1000, res(ram=85))
        con = sqlite3.connect(self.api.AVISOS_DB)
        self.addCleanup(con.close)
        with self.assertRaises(sqlite3.IntegrityError):
            con.execute(
                "INSERT INTO avisos (clave, estado, tono, nivel, que, consejo,"
                " desde) VALUES ('memoria', 'abierta', 'warn', 'alta', 'x', 'y', 1)")


class SinEscrituraInnecesariaTest(BaseAvisos):
    """La app pregunta cada 10 s: una lectura que no cambia nada no escribe."""

    def instrumentar(self):
        sentencias = []
        original = self.api._avisos_conectar

        def conectar():
            con = original()
            con.set_trace_callback(sentencias.append)
            return con

        self.api._avisos_conectar = conectar
        return sentencias

    @staticmethod
    def escrituras(sentencias):
        return [s for s in sentencias
                if s.lstrip().upper().startswith(("INSERT", "UPDATE", "DELETE"))]

    def test_lecturas_identicas_no_escriben(self):
        self.sync(1000, res(ram=85))  # abre el aviso y hace la poda inicial
        sentencias = self.instrumentar()
        for i in range(20):
            self.sync(1010 + i * 10, res(ram=85))
        self.assertEqual(self.escrituras(sentencias), [])

    def test_cambiar_solo_el_porcentaje_no_escribe(self):
        self.sync(1000, res(ram=85))
        sentencias = self.instrumentar()
        for i, ram in enumerate((86, 87, 88, 89, 85, 84, 90)):
            self.sync(1010 + i, res(ram=ram))
        self.assertEqual(self.escrituras(sentencias), [])

    def test_sin_incidencias_tampoco_escribe(self):
        self.sync(1000)
        sentencias = self.instrumentar()
        for i in range(10):
            self.sync(1010 + i)
        self.assertEqual(self.escrituras(sentencias), [])

    def test_un_cambio_real_si_escribe(self):
        self.sync(1000, res(ram=85))
        sentencias = self.instrumentar()
        self.sync(1100, res(ram=95))
        self.assertEqual(len(self.escrituras(sentencias)), 1)


class PodaTest(BaseAvisos):
    def abrir_y_resolver(self, n, t0):
        for i in range(n):
            self.sync(t0 + 10 * i, res(ram=85))
            self.sync(t0 + 10 * i + 5)

    def test_poda_los_resueltos_antiguos_y_no_toca_los_pendientes(self):
        self.api.AVISOS_RETENCION_DIAS = 30
        self.sync(0, res(ram=85))
        self.sync(100)                       # resuelta en t=100
        self.sync(200, res(cpu=95))          # sigue pendiente, tambien antigua
        ahora = 100 + 31 * 86400
        self.sync(ahora, res(cpu=95))        # no resuelve nada: no poda
        self.assertEqual(len(self.filas()), 2)
        self.sync(ahora + 10, res(cpu=95, disco=85))   # abre otra
        self.sync(ahora + 20, res(disco=85))           # resuelve cpu -> poda
        claves = [(f[1], f[2]) for f in self.filas()]
        self.assertNotIn(("memoria", "resuelta"), claves)
        self.assertIn(("cpu", "resuelta"), claves)
        self.assertIn(("disco", "abierta"), claves)

    def test_limite_de_filas_resueltas_conserva_las_mas_recientes(self):
        self.api.AVISOS_MAX_RESUELTOS = 5
        self.abrir_y_resolver(12, 1000)
        resueltas = [f for f in self.filas() if f[2] == "resuelta"]
        self.assertEqual(len(resueltas), 5)
        self.assertEqual([f[0] for f in resueltas], [8, 9, 10, 11, 12])

    def test_el_limite_nunca_borra_pendientes(self):
        self.api.AVISOS_MAX_RESUELTOS = 1
        self.abrir_y_resolver(3, 1000)
        self.sync(5000, res(ram=85))
        estados = [f[2] for f in self.filas()]
        self.assertEqual(estados.count("abierta"), 1)
        self.assertEqual(estados.count("resuelta"), 1)


class ReconocerTest(BaseAvisos):
    def test_reconocer_cambia_el_estado_y_deja_auditoria(self):
        aviso = self.sync(1000, res(ram=85))[0]
        datos, fallo = self.api.reconocer_aviso("maestro1", aviso["id"], ahora=1050)
        self.assertIsNone(fallo)
        self.assertTrue(datos["cambio"])
        self.assertEqual(datos["aviso"]["estado"], "reconocida")
        self.assertEqual(datos["aviso"]["reconocida_por"], "maestro1")
        self.assertEqual(datos["aviso"]["reconocida_en"], 1050)
        ev = self.eventos()
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0]["accion"], "reconocer")
        self.assertEqual(ev[0]["quien"], "maestro1")
        self.assertEqual(ev[0]["objetivo"], "aviso:%d:memoria" % aviso["id"])

    def test_reconocer_dos_veces_es_idempotente_y_no_reaudita(self):
        aviso = self.sync(1000, res(ram=85))[0]
        self.api.reconocer_aviso("maestro1", aviso["id"], ahora=1050)
        datos, fallo = self.api.reconocer_aviso("admin", aviso["id"], ahora=1060)
        self.assertIsNone(fallo)
        self.assertFalse(datos["cambio"])
        self.assertEqual(datos["aviso"]["reconocida_por"], "maestro1")
        self.assertEqual(len(self.eventos()), 1)

    def test_reconocer_algo_inexistente_o_resuelto_no_revienta(self):
        datos, fallo = self.api.reconocer_aviso("maestro1", 999)
        self.assertIsNone(datos)
        self.assertEqual(fallo[0], 404)
        aviso = self.sync(1000, res(ram=85))[0]
        self.sync(1100)
        datos, fallo = self.api.reconocer_aviso("maestro1", aviso["id"])
        self.assertEqual(fallo[0], 409)
        self.assertEqual(self.eventos(), [])

    def test_la_accion_esta_en_la_lista_blanca_de_auditoria(self):
        self.api.registrar_evento("maestro1", "reconocer", "aviso:1:memoria")
        self.assertEqual(self.eventos()[0]["accion"], "reconocer")


class HistorialTest(BaseAvisos):
    def preparar(self):
        self.sync(1000, res(ram=85))                 # 1 memoria
        self.sync(1100, res(ram=85, cpu=95))         # 2 cpu
        self.api.reconocer_aviso("maestro1", 2, ahora=1110)
        self.sync(1200, res(cpu=95))                 # memoria resuelta

    def test_filtra_por_estado(self):
        self.preparar()
        h = self.api.historial_avisos
        self.assertEqual([a["id"] for a in h("todas")["avisos"]], [2, 1])
        self.assertEqual([a["id"] for a in h("resuelta")["avisos"]], [1])
        self.assertEqual([a["id"] for a in h("reconocida")["avisos"]], [2])
        self.assertEqual(h("abierta")["avisos"], [])
        self.assertEqual([a["id"] for a in h("pendientes")["avisos"]], [2])
        resuelta = h("resuelta")["avisos"][0]
        self.assertEqual((resuelta["desde"], resuelta["hasta"]), (1000, 1200))

    def test_pagina_con_cursor(self):
        for i in range(5):
            self.sync(1000 + 10 * i, res(ram=85))
            self.sync(1005 + 10 * i)
        p1 = self.api.historial_avisos("todas", limite=2)
        self.assertEqual([a["id"] for a in p1["avisos"]], [5, 4])
        self.assertTrue(p1["hay_mas"])
        p2 = self.api.historial_avisos("todas", limite=2, desde=p1["siguiente_desde"])
        self.assertEqual([a["id"] for a in p2["avisos"]], [3, 2])
        p3 = self.api.historial_avisos("todas", limite=2, desde=p2["siguiente_desde"])
        self.assertEqual([a["id"] for a in p3["avisos"]], [1])
        self.assertFalse(p3["hay_mas"])
        self.assertIsNone(p3["siguiente_desde"])

    def test_parametros_invalidos_son_valueerror(self):
        for kw in ({"estado": "inventado"}, {"limite": 0}, {"limite": 101},
                   {"limite": "x"}, {"desde": "abc"}):
            with self.assertRaises(ValueError, msg=str(kw)):
                self.api.historial_avisos(**kw)


class BaseRotaTest(BaseAvisos):
    def test_con_el_fichero_corrupto_los_avisos_siguen_como_antes(self):
        Path(self.api.AVISOS_DB).write_bytes(b"esto no es sqlite" * 100)
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            out = self.sync(1000, res(ram=85))
            otra = self.sync(1010, res(ram=85))
        self.assertEqual(out[0]["que"], "La memoria llego al 85%")
        self.assertEqual(out[0]["estado"], "abierta")
        self.assertNotIn("id", out[0])
        self.assertEqual(len(otra), 1)
        self.assertIn("HISTORIAL DE AVISOS NO DISPONIBLE", err.getvalue())
        # Un solo aviso en el journal aunque la app siga preguntando.
        self.assertEqual(err.getvalue().count("NO DISPONIBLE"), 1)

    def test_con_el_directorio_inexistente_tampoco_cae(self):
        self.api.AVISOS_DB = str(Path(self.tmp.name) / "no" / "existe" / "a.db")
        with contextlib.redirect_stderr(io.StringIO()):
            out = self.sync(1000, res(ram=95))
        self.assertEqual(out[0]["tono"], "crit")

    def test_reconocer_e_historial_responden_con_error_claro(self):
        Path(self.api.AVISOS_DB).write_bytes(b"basura" * 100)
        with contextlib.redirect_stderr(io.StringIO()):
            datos, fallo = self.api.reconocer_aviso("maestro1", 1)
            self.assertEqual(fallo[0], 503)
            with self.assertRaises(self.api.HistorialNoDisponible):
                self.api.historial_avisos()

    def test_se_recupera_sola_cuando_la_base_vuelve(self):
        Path(self.api.AVISOS_DB).write_bytes(b"basura" * 100)
        with contextlib.redirect_stderr(io.StringIO()):
            self.sync(1000, res(ram=85))
        Path(self.api.AVISOS_DB).unlink()
        out = self.sync(1100, res(ram=85))
        self.assertIn("id", out[0])


class HttpAvisosTest(BaseAvisos):
    def setUp(self):
        super().setUp()
        api = self.api
        api.TOKEN = "token-fijo-de-prueba"
        api._sesiones_api.clear()
        api._intentos_login.clear()
        self.estado = {"r": res(ram=85)}
        api.recursos = lambda: self.estado["r"]
        api.servicios = lambda: []
        api.sesiones = lambda: dict(SES)
        sal = bytes(range(32))
        digest = hashlib.sha256(
            ("correcta" + sal.hex().upper()).encode("utf-8")).hexdigest().upper()
        self.fila = [[sal.hex().upper(), digest, "0", "maestros"]]
        # La consulta de revalidacion de la cuenta (disabled) la contesta aparte.
        api.sql = lambda c: [["0"]] if "'ausente'" in c else self.fila
        self.servidor = api.ThreadingHTTPServer(("127.0.0.1", 0), api.Handler)
        self.servidor.daemon_threads = True
        self.hilo = threading.Thread(target=self.servidor.serve_forever, daemon=True)
        self.hilo.start()
        self.addCleanup(self.cerrar)

    def cerrar(self):
        self.servidor.shutdown()
        self.servidor.server_close()
        self.hilo.join(timeout=2)

    def pedir(self, metodo, ruta, token=None, cuerpo=None):
        con = http.client.HTTPConnection("127.0.0.1", self.servidor.server_address[1],
                                         timeout=3)
        cab = {"Authorization": "Bearer " + token} if token else {}
        datos = None
        if cuerpo is not None:
            datos = json.dumps(cuerpo).encode()
            cab["Content-Type"] = "application/json"
        con.request(metodo, ruta, body=datos, headers=cab)
        r = con.getresponse()
        cont = json.loads(r.read().decode("utf-8"))
        con.close()
        return r.status, cont

    def sesion(self, grupos):
        self.fila[0][3] = grupos
        _, s = self.pedir("POST", "/api/v1/sesion",
                          cuerpo={"usuario": "u1", "contrasena": "correcta"})
        return s["token"]

    def test_alertas_y_estado_devuelven_lo_pendiente_con_id(self):
        t = self.sesion("maestros")
        _, a = self.pedir("GET", "/api/v1/alertas", t)
        self.assertEqual(a["alertas"][0]["estado"], "abierta")
        self.assertEqual(a["alertas"][0]["id"], 1)
        self.estado["r"] = res()
        _, a = self.pedir("GET", "/api/v1/alertas", t)
        self.assertEqual([x["tono"] for x in a["alertas"]], ["ok"])
        _, h = self.pedir("GET", "/api/v1/avisos?estado=resuelta", t)
        self.assertEqual([x["id"] for x in h["avisos"]], [1])
        self.assertIsNotNone(h["avisos"][0]["hasta"])

    def test_reconocer_por_http_codigos_y_permisos(self):
        maestro = self.sesion("maestros")
        self.pedir("GET", "/api/v1/alertas", maestro)
        alumno = self.sesion("alumnos")

        codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer?id=1", alumno)
        self.assertEqual(codigo, 403)
        codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer?id=1")
        self.assertEqual(codigo, 401)
        codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer", maestro)
        self.assertEqual(codigo, 400)
        codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer?id=abc", maestro)
        self.assertEqual(codigo, 400)
        codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer?id=99", maestro)
        self.assertEqual(codigo, 404)
        # Solo los dos inicios de sesion: ningun rechazo dejo un "reconocer".
        self.assertEqual([e["accion"] for e in self.eventos()], ["acceso", "acceso"])

        codigo, cuerpo = self.pedir("POST", "/api/v1/avisos/reconocer?id=1", maestro)
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["aviso"]["estado"], "reconocida")
        self.assertEqual([e["accion"] for e in self.eventos()],
                         ["acceso", "acceso", "reconocer"])

        _, a = self.pedir("GET", "/api/v1/alertas", maestro)
        self.assertEqual(a["alertas"][0]["estado"], "reconocida")

        self.estado["r"] = res()
        self.pedir("GET", "/api/v1/alertas", maestro)
        codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer?id=1", maestro)
        self.assertEqual(codigo, 409)

    def test_con_la_base_rota_la_api_sigue_respondiendo(self):
        t = self.sesion("maestros")
        Path(self.api.AVISOS_DB).write_bytes(b"roto" * 200)
        with contextlib.redirect_stderr(io.StringIO()):
            codigo, a = self.pedir("GET", "/api/v1/alertas", t)
            self.assertEqual(codigo, 200)
            self.assertEqual(a["alertas"][0]["estado"], "abierta")
            self.assertNotIn("id", a["alertas"][0])
            codigo, e = self.pedir("GET", "/api/v1/estado", t)
            self.assertEqual(codigo, 200)
            self.assertEqual(e["alertas"][0]["tono"], "warn")
            codigo, _ = self.pedir("GET", "/api/v1/avisos", t)
            self.assertEqual(codigo, 503)
            codigo, _ = self.pedir("POST", "/api/v1/avisos/reconocer?id=1", t)
            self.assertEqual(codigo, 503)

    def test_filtro_invalido_es_400(self):
        t = self.sesion("maestros")
        codigo, _ = self.pedir("GET", "/api/v1/avisos?estado=nada", t)
        self.assertEqual(codigo, 400)
        codigo, _ = self.pedir("GET", "/api/v1/avisos?limite=500", t)
        self.assertEqual(codigo, 400)


if __name__ == "__main__":
    unittest.main()
