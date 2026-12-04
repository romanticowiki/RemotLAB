"""Contrato de autenticacion y actividad de la API de Aula Remota."""

import hashlib
import http.client
import importlib.util
import json
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
API_PATH = ROOT / "roles" / "api" / "files" / "api.py"


def cargar_api():
    spec = importlib.util.spec_from_file_location("aula_remota_api_sesion", API_PATH)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


class SesionApiTest(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.api.TOKEN = "token-fijo-de-prueba"
        self.api._sesiones_api.clear()
        self.api._intentos_login.clear()

    @staticmethod
    def fila_usuario(contrasena, grupos="maestros", disabled="0"):
        sal = bytes(range(32))
        digest = hashlib.sha256(
            (contrasena + sal.hex().upper()).encode("utf-8")
        ).hexdigest().upper()
        return [[sal.hex().upper(), digest, disabled, grupos]]

    def test_valida_hash_de_guacamole_y_devuelve_rol(self):
        self.api.sql = lambda _consulta: self.fila_usuario("correcta")

        identidad = self.api.autenticar_usuario("maestro1", "correcta")

        self.assertEqual(identidad, {"usuario": "maestro1", "rol": "maestro"})

    def test_rechaza_contrasena_incorrecta_cuenta_deshabilitada_y_grupo_desconocido(self):
        self.api.sql = lambda _consulta: self.fila_usuario("correcta")
        self.assertIsNone(self.api.autenticar_usuario("maestro1", "incorrecta"))

        self.api.sql = lambda _consulta: self.fila_usuario("correcta", disabled="1")
        self.assertIsNone(self.api.autenticar_usuario("maestro1", "correcta"))

        self.api.sql = lambda _consulta: self.fila_usuario("correcta", grupos="invitados")
        self.assertIsNone(self.api.autenticar_usuario("maestro1", "correcta"))

    def test_token_temporal_caduca_y_el_token_fijo_sigue_funcionando(self):
        with mock.patch.object(self.api.secrets, "token_urlsafe", return_value="temporal"):
            sesion = self.api.crear_sesion_temporal(
                {"usuario": "maestro1", "rol": "maestro"}, ahora=1000
            )

        self.assertEqual(sesion["vence_en"], 43200)
        self.assertEqual(
            self.api.identidad_token("temporal", ahora=1001)["usuario"], "maestro1"
        )
        self.assertIsNone(self.api.identidad_token("temporal", ahora=44201))
        # El token estatico sigue aceptandose, pero YA NO es administrador
        # (ver test_api_supabase.py): es un rol de servicio con ambito minimo.
        servicio = self.api.identidad_token("token-fijo-de-prueba", ahora=999999)
        self.assertEqual(servicio["rol"], "servicio")
        self.assertEqual(servicio["origen"], "servicio")

    def test_quinto_fallo_bloquea_la_ip_por_cinco_minutos(self):
        for intento in range(1, 5):
            bloqueado = self.api.registrar_fallo_login("203.0.113.10", ahora=1000 + intento)
            self.assertFalse(bloqueado)

        self.assertTrue(self.api.registrar_fallo_login("203.0.113.10", ahora=1005))
        self.assertTrue(self.api.login_bloqueado("203.0.113.10", ahora=1100))
        self.assertFalse(self.api.login_bloqueado("203.0.113.10", ahora=1306))

    def test_rbac_no_da_controles_de_maestro_a_un_alumno(self):
        alumno = {"usuario": "alumno1", "rol": "alumno", "heredado": False}
        maestro = {"usuario": "maestro1", "rol": "maestro", "heredado": False}
        servicio = self.api.identidad_servicio()

        self.assertFalse(self.api.puede_controlar(alumno))
        self.assertTrue(self.api.puede_controlar(maestro))
        self.assertFalse(self.api.puede_controlar(servicio))

        self.api.CONEXIONES_USUARIO = {
            "PC-Alumno-1": "alumno1",
            "PC-Maestro-1": "maestro1",
        }
        self.assertTrue(self.api.puede_abrir_escritorio(alumno, "PC-Alumno-1"))
        self.assertFalse(self.api.puede_abrir_escritorio(alumno, "PC-Maestro-1"))
        self.assertTrue(self.api.puede_abrir_escritorio(maestro, "PC-Alumno-1"))


class ActividadApiTest(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()

    def test_actividad_tolera_lineas_danadas_filtra_y_pagina_sin_saltar_empates(self):
        eventos = [
            {"ts": "2026-11-30T10:00:00Z", "quien": "maestro1", "accion": "acceso", "objetivo": "PC-1"},
            {"ts": "2026-11-30T10:01:00Z", "quien": "maestro1", "accion": "congelar", "objetivo": "alumno1"},
            {"ts": "2026-11-30T10:01:00Z", "quien": "maestro1", "accion": "expulsar", "objetivo": "alumno1"},
        ]
        with tempfile.TemporaryDirectory() as tmp:
            ruta = Path(tmp) / "eventos.jsonl"
            ruta.write_text(
                json.dumps(eventos[0]) + "\n" + "{rota\n" +
                json.dumps(eventos[1]) + "\n" + json.dumps(eventos[2]) + "\n",
                encoding="utf-8",
            )
            self.api.EVENTOS_RUTA = str(ruta)

            primera = self.api.actividad(limite=1)
            segunda = self.api.actividad(desde=primera["siguiente_desde"], limite=1)
            seguridad = self.api.actividad(tipo="seguridad", limite=10)

        self.assertEqual(primera["eventos"][0]["accion"], "expulsar")
        self.assertEqual(segunda["eventos"][0]["accion"], "congelar")
        self.assertEqual([e["accion"] for e in seguridad["eventos"]], ["expulsar"])
        self.assertTrue(primera["hay_mas"])
        self.assertNotIn("_ordinal", primera["eventos"][0])

    def test_actividad_ausente_es_vacia_y_parametros_invalidos_fallan(self):
        self.api.EVENTOS_RUTA = str(Path(tempfile.gettempdir()) / "no-existe-aula-remota.jsonl")
        self.assertEqual(self.api.actividad()["eventos"], [])
        with self.assertRaises(ValueError):
            self.api.actividad(tipo="inventado")
        with self.assertRaises(ValueError):
            self.api.actividad(limite=0)

    def test_servidor_conserva_puerto_y_anade_direccion(self):
        self.api.obtener_ip_privada = lambda: "10.0.77.58"
        self.api.arranque = lambda: {"texto": "2 h"}
        self.api.estados_contenedores = lambda nombres: {
            n: ("ok", "Operativo", "") for n in nombres}
        self.api._correr = lambda *_a, **_k: None
        self.api.puerto_escucha = lambda _puerto, _host="127.0.0.1": False

        servidor = self.api.servicios()[0]

        self.assertEqual(servidor["direccion"], "10.0.77.58")
        self.assertEqual(servidor["puerto"], "10.0.77.58")


class ContratoHttpTest(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.api.TOKEN = "token-fijo-de-prueba"
        self.api._sesiones_api.clear()
        self.api._intentos_login.clear()
        self.temp = tempfile.TemporaryDirectory()
        self.api.EVENTOS_RUTA = str(Path(self.temp.name) / "eventos.jsonl")

        sal = bytes(range(32))
        digest = hashlib.sha256(
            ("correcta" + sal.hex().upper()).encode("utf-8")
        ).hexdigest().upper()
        self.fila = [[sal.hex().upper(), digest, "0", "maestros"]]
        self.cuenta_disabled = "0"
        # La consulta de revalidacion de la cuenta (disabled) la contesta aparte.
        self.api.sql = lambda c: ([[self.cuenta_disabled]] if "'ausente'" in c
                                  else self.fila)

        self.servidor = self.api.ThreadingHTTPServer(
            ("127.0.0.1", 0), self.api.Handler
        )
        self.servidor.daemon_threads = True
        self.hilo = threading.Thread(target=self.servidor.serve_forever, daemon=True)
        self.hilo.start()

    def tearDown(self):
        self.servidor.shutdown()
        self.servidor.server_close()
        self.hilo.join(timeout=2)
        self.temp.cleanup()

    def peticion(self, metodo, ruta, cuerpo=None, token=None, content_type="application/json"):
        conexion = http.client.HTTPConnection(
            "127.0.0.1", self.servidor.server_address[1], timeout=3
        )
        cabeceras = {}
        datos = None
        if cuerpo is not None:
            datos = json.dumps(cuerpo).encode("utf-8")
            cabeceras["Content-Type"] = content_type
        if token:
            cabeceras["Authorization"] = "Bearer " + token
        conexion.request(metodo, ruta, body=datos, headers=cabeceras)
        respuesta = conexion.getresponse()
        contenido = json.loads(respuesta.read().decode("utf-8"))
        conexion.close()
        return respuesta.status, contenido

    def test_login_entrega_token_que_autoriza_actividad(self):
        codigo, sesion = self.peticion(
            "POST", "/api/v1/sesion",
            {"usuario": "maestro1", "contrasena": "correcta"},
        )
        self.assertEqual(codigo, 200)
        self.assertEqual(sesion["rol"], "maestro")

        codigo, actividad_real = self.peticion(
            "GET", "/api/v1/actividad?limite=10", token=sesion["token"]
        )
        self.assertEqual(codigo, 200)
        # El unico evento es el propio inicio de sesion (API-03).
        self.assertEqual([(e["accion"], e["resultado"], e["quien"])
                          for e in actividad_real["eventos"]],
                         [("acceso", "ok", "maestro1")])

    def test_login_exige_json_y_alumno_no_puede_controlar(self):
        codigo, error = self.peticion(
            "POST", "/api/v1/sesion",
            {"usuario": "maestro1", "contrasena": "correcta"},
            content_type="text/plain",
        )
        self.assertEqual(codigo, 400)
        self.assertIn("detalle", error)

        self.fila[0][3] = "alumnos"
        codigo, sesion = self.peticion(
            "POST", "/api/v1/sesion",
            {"usuario": "alumno1", "contrasena": "correcta"},
        )
        self.assertEqual(codigo, 200)
        codigo, error = self.peticion(
            "POST", "/api/v1/congelar?usuario=alumno1", token=sesion["token"]
        )
        self.assertEqual(codigo, 403)
        self.assertIn("detalle", error)


if __name__ == "__main__":
    unittest.main()
