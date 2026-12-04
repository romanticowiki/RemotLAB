"""La API de Aula Remota acepta el JWT de Supabase y autoriza por permiso.

Todo es local: un par de claves ES256 propio generado aqui, un doble del JWKS y
un doble de rpc/mi_sesion (se sustituye urllib.request.urlopen dentro del modulo
de autorizacion). No se toca el proyecto real de Supabase ni la red.
"""

import base64
import contextlib
import email.message
import http.client
import importlib.util
import io
import json
import os
import sys
import tempfile
import threading
import types
import time
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

import jwt
from cryptography.hazmat.primitives.asymmetric import ec

ROOT = Path(__file__).resolve().parents[1]
API_PATH = ROOT / "roles" / "api" / "files" / "api.py"

URL = "https://proyecto-de-prueba.supabase.co"
EMISOR = URL + "/auth/v1"
CLAVE_PUB = "sb_publishable_de_prueba"
KID = "kid-de-prueba"
UUID_ADMIN = "11111111-1111-4111-8111-111111111111"
CORREO_ADMIN = "admin@uteq.edu.mx"
TOKEN_ESTATICO = "token-estatico-de-prueba"

TODOS = [
    "app.acceder", "infraestructura.consultar", "infraestructura.encender",
    "infraestructura.apagar", "infraestructura.reiniciar",
    "auditoria.consultar", "escritorios.observar", "sesiones.expulsar",
    "sesiones.readmitir", "sesiones.congelar", "sesiones.descongelar",
    "avisos.reconocer",
]

# (metodo, ruta con parametros, permiso)
RUTAS = [
    ("GET", "/api/v1/estado", "infraestructura.consultar"),
    ("GET", "/", "infraestructura.consultar"),
    ("GET", "/api/v1/recursos", "infraestructura.consultar"),
    ("GET", "/api/v1/servicios", "infraestructura.consultar"),
    ("GET", "/api/v1/sesiones", "infraestructura.consultar"),
    ("GET", "/api/v1/alertas", "infraestructura.consultar"),
    ("GET", "/api/v1/avisos", "infraestructura.consultar"),
    ("GET", "/api/v1/actividad", "auditoria.consultar"),
    ("GET", "/api/v1/escritorio?conexion=PC-1", "escritorios.observar"),
    ("POST", "/api/v1/expulsar?usuario=alumno1", "sesiones.expulsar"),
    ("POST", "/api/v1/readmitir?usuario=alumno1", "sesiones.readmitir"),
    ("POST", "/api/v1/congelar?usuario=alumno1", "sesiones.congelar"),
    ("POST", "/api/v1/descongelar?usuario=alumno1", "sesiones.descongelar"),
    ("POST", "/api/v1/avisos/reconocer?id=1", "avisos.reconocer"),
]


def cargar_api():
    spec = importlib.util.spec_from_file_location("aula_remota_api_supabase", API_PATH)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


def _b64u(n):
    return base64.urlsafe_b64encode(n.to_bytes(32, "big")).rstrip(b"=").decode()


def jwk_de(privada, kid):
    """JWK construido a mano: ECAlgorithm.to_jwk no existe en PyJWT 2.3.0 (el de
    Ubuntu 22.04), asi que las pruebas no pueden depender de el."""
    n = privada.public_key().public_numbers()
    return {"kty": "EC", "crv": "P-256", "x": _b64u(n.x), "y": _b64u(n.y),
            "kid": kid, "alg": "ES256", "use": "sig"}


def b64(d):
    return base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b"=").decode()


class RespuestaFalsa:
    def __init__(self, cuerpo):
        self._cuerpo = json.dumps(cuerpo).encode()

    def read(self, _n=-1):
        return self._cuerpo

    def __enter__(self):
        return self

    def __exit__(self, *_a):
        return False


class Base(unittest.TestCase):
    """Servidor HTTP real con la API cargada y Supabase simulado."""

    def setUp(self):
        self.api = cargar_api()
        api = self.api
        api.TOKEN = TOKEN_ESTATICO
        api.SUPABASE_URL = URL
        api.SUPABASE_CLAVE_PUBLICABLE = CLAVE_PUB
        api.SUPABASE_EMISOR = ""
        api.SUPABASE_AUDIENCIA = "authenticated"
        api._sesiones_api.clear()
        api._intentos_login.clear()
        api._cache_sesiones = None
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        api.EVENTOS_RUTA = str(Path(self.temp.name) / "eventos.jsonl")

        self.priv = ec.generate_private_key(ec.SECP256R1())
        self.mod = api._modulo_autorizacion()
        self.assertIsNotNone(self.mod)
        self.mod._reiniciar_jwks()
        self.addCleanup(self.mod._reiniciar_jwks)
        self.jwks_patch = mock.patch.object(
            self.mod, "_descargar_jwks",
            lambda url, tiempo_limite=8: {"keys": [jwk_de(self.priv, KID)]})
        self.jwks_patch.start()
        self.addCleanup(self.jwks_patch.stop)

        # Supabase simulado: sub -> sesion. caido=True simula una caida de red.
        self.sesiones = {UUID_ADMIN: self.sesion_admin(TODOS)}
        self.caido = False
        self.consultas = 0
        patch_url = mock.patch.object(self.mod.urllib.request, "urlopen",
                                      self.urlopen_falso)
        patch_url.start()
        self.addCleanup(patch_url.stop)

        self.llamadas = []
        self.instalar_dobles()

        self.fila = [["00" * 32, "00" * 32, "0", "alumnos"]]
        self.cuenta_disabled = "0"
        api.sql = lambda _c: self.fila
        self.servidor = api.ThreadingHTTPServer(("127.0.0.1", 0), api.Handler)
        self.servidor.daemon_threads = True
        self.hilo = threading.Thread(target=self.servidor.serve_forever, daemon=True)
        self.hilo.start()
        self.addCleanup(self.cerrar)

    def cerrar(self):
        self.servidor.shutdown()
        self.servidor.server_close()
        self.hilo.join(timeout=2)

    # ---- dobles
    @staticmethod
    def sesion_admin(permisos, habilitado=True, correo=CORREO_ADMIN, uid=UUID_ADMIN):
        return {"usuario_id": uid, "correo": correo, "nombre_completo": "Admin",
                "habilitado": habilitado, "roles": ["admin"], "permisos": list(permisos)}

    def urlopen_falso(self, req, timeout=None):
        self.consultas += 1
        if self.caido:
            raise urllib.error.URLError("sin red")
        token = req.get_header("Authorization").split(" ", 1)[1]
        sub = jwt.decode(token, options={"verify_signature": False})["sub"]
        fila = self.sesiones.get(sub)
        return RespuestaFalsa([fila] if fila else [])

    def instalar_dobles(self):
        api = self.api

        def doble(nombre, valor):
            def f(*a, **k):
                self.llamadas.append(nombre)
                return valor
            return f

        api.estado_completo = doble("estado", {"ok": True})
        api.recursos = doble("recursos", {"ok": True})
        api.servicios = doble("servicios", [])
        api.sesiones = doble("sesiones", {"ok": True})
        api.avisos_actuales = doble("alertas", [])
        api.historial_avisos = doble("avisos", {"avisos": []})
        api.actividad = doble("actividad", {"eventos": []})
        api.escritorio = doble("escritorio", ({"url": "x"}, None))
        api.comprobar_escritorio = doble("comprobar", ({"ok": True, "conexion": "PC-1"}, None))

        def accion(nombre, accion_evento):
            def f(actor, usuario, *resto):
                self.llamadas.append(nombre)
                api.auditar(actor, accion_evento, usuario)
                return {"ok": True}, None
            return f

        api.expulsar = accion("expulsar", "expulsar")
        api.readmitir = accion("readmitir", "salida")
        api.congelar = lambda actor, usuario, c=True: accion(
            "congelar" if c else "descongelar", "congelar")(actor, usuario)

        def reconocer(actor, aviso_id, ahora=None):
            self.llamadas.append("reconocer")
            api.auditar(actor, "reconocer", "aviso:%d" % aviso_id)
            return {"aviso": {"estado": "reconocida"}}, None

        api.reconocer_aviso = reconocer

    # ---- jwt
    def claims(self, **extra):
        ahora = int(time.time())
        c = {"iss": EMISOR, "aud": "authenticated", "sub": UUID_ADMIN,
             "email": CORREO_ADMIN, "exp": ahora + 3600, "iat": ahora}
        c.update(extra)
        return {k: v for k, v in c.items() if v is not None}

    def jwt(self, **extra):
        return jwt.encode(self.claims(**extra), self.priv, algorithm="ES256",
                          headers={"kid": KID})

    # ---- http
    def pedir(self, metodo, ruta, token=None, cuerpo=None):
        con = http.client.HTTPConnection("127.0.0.1", self.servidor.server_address[1],
                                         timeout=5)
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

    def eventos(self):
        ruta = Path(self.api.EVENTOS_RUTA)
        if not ruta.exists():
            return []
        return [json.loads(l) for l in ruta.read_text(encoding="utf-8").splitlines()]

    def sesion_guacamole(self, grupos, usuario="u1"):
        sal = bytes(range(32))
        import hashlib
        digest = hashlib.sha256(("correcta" + sal.hex().upper()).encode()).hexdigest().upper()
        self.fila = [[sal.hex().upper(), digest, "0", grupos]]
        # La consulta de revalidacion de la cuenta (disabled) la contesta aparte.
        self.api.sql = lambda c: ([[self.cuenta_disabled]] if "'ausente'" in c
                                  else self.fila)
        _, s = self.pedir("POST", "/api/v1/sesion",
                          cuerpo={"usuario": usuario, "contrasena": "correcta"})
        return s["token"]


class RutasPorPermisoTest(Base):
    def test_cada_ruta_con_su_permiso_pasa(self):
        for metodo, ruta, permiso in RUTAS:
            with self.subTest(ruta=ruta):
                self.sesiones[UUID_ADMIN] = self.sesion_admin(["app.acceder", permiso])
                self.llamadas.clear()
                codigo, _ = self.pedir(metodo, ruta, self.jwt())
                self.assertEqual(codigo, 200)
                self.assertEqual(len(self.llamadas), 1)

    def test_cada_ruta_sin_su_permiso_da_403_y_no_ejecuta_nada(self):
        for metodo, ruta, permiso in RUTAS:
            with self.subTest(ruta=ruta):
                resto = [p for p in TODOS if p != permiso]
                self.sesiones[UUID_ADMIN] = self.sesion_admin(resto)
                self.llamadas.clear()
                self.api._cache_sesiones = None
                codigo, cuerpo = self.pedir(metodo, ruta, self.jwt())
                self.assertEqual(codigo, 403)
                self.assertEqual(cuerpo["motivo"], "sin_permiso")
                self.assertEqual(self.llamadas, [])

    def test_sin_app_acceder_no_hay_acceso_aunque_tenga_el_permiso(self):
        self.sesiones[UUID_ADMIN] = self.sesion_admin(["infraestructura.consultar"])
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual(codigo, 403)
        self.assertEqual(cuerpo["motivo"], "sin_permiso")

    def test_salud_es_publica(self):
        codigo, _ = self.pedir("GET", "/api/v1/salud")
        self.assertEqual(codigo, 200)

    def test_sin_token_o_token_opaco_desconocido_es_401(self):
        self.assertEqual(self.pedir("GET", "/api/v1/estado")[0], 401)
        self.assertEqual(self.pedir("GET", "/api/v1/estado", "opaco-desconocido")[0], 401)


class JwtInvalidoTest(Base):
    def test_admin_deshabilitado_con_jwt_vigente_es_403(self):
        self.sesiones[UUID_ADMIN] = self.sesion_admin(TODOS, habilitado=False)
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual((codigo, cuerpo["motivo"]), (403, "deshabilitado"))
        codigo, _ = self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", self.jwt())
        self.assertEqual(codigo, 403)
        self.assertEqual(self.llamadas, [])

    def test_sin_perfil_es_403(self):
        self.sesiones.clear()
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual((codigo, cuerpo["motivo"]), (403, "sin_perfil"))

    def test_jwt_manipulado_es_401_y_no_consulta_a_supabase(self):
        cabecera, payload, firma = self.jwt().split(".")
        falso = dict(self.claims(), sub="22222222-2222-4222-8222-222222222222")
        manipulado = ".".join([cabecera, b64(falso), firma])
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", manipulado)
        self.assertEqual((codigo, cuerpo["motivo"]), (401, "firma"))
        self.assertEqual(self.consultas, 0)

    def test_jwt_firmado_con_otra_clave_es_401(self):
        otra = ec.generate_private_key(ec.SECP256R1())
        token = jwt.encode(self.claims(), otra, algorithm="ES256", headers={"kid": KID})
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", token)
        self.assertEqual((codigo, cuerpo["motivo"]), (401, "firma"))

    def test_jwt_caducado_es_401(self):
        codigo, cuerpo = self.pedir(
            "GET", "/api/v1/estado", self.jwt(exp=int(time.time()) - 5))
        self.assertEqual((codigo, cuerpo["motivo"]), (401, "caducado"))

    def test_emisor_incorrecto_es_401(self):
        codigo, cuerpo = self.pedir(
            "GET", "/api/v1/estado", self.jwt(iss="https://otro.supabase.co/auth/v1"))
        self.assertEqual((codigo, cuerpo["motivo"]), (401, "emisor"))

    def test_audiencia_incorrecta_es_401(self):
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", self.jwt(aud="anon"))
        self.assertEqual((codigo, cuerpo["motivo"]), (401, "audiencia"))

    def test_alg_none_y_hs256_son_401(self):
        sin_firma = ".".join([b64({"alg": "none", "typ": "JWT", "kid": KID}),
                              b64(self.claims()), ""])
        self.assertEqual(self.pedir("GET", "/api/v1/estado", sin_firma)[0], 401)
        hs = jwt.encode(self.claims(), "x" * 40, algorithm="HS256", headers={"kid": KID})
        self.assertEqual(self.pedir("GET", "/api/v1/estado", hs)[0], 401)
        self.assertEqual(self.llamadas, [])

    def test_emisor_configurado_por_variable(self):
        self.api.SUPABASE_EMISOR = "https://otro.supabase.co/auth/v1"
        codigo, cuerpo = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual((codigo, cuerpo["motivo"]), (401, "emisor"))

    def test_sin_bibliotecas_rechaza_con_503(self):
        with mock.patch.dict(sys.modules, {"jwt": None}):
            codigo, cuerpo = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual((codigo, cuerpo["motivo"]), (503, "sin_biblioteca"))
        self.assertEqual(self.llamadas, [])

    def test_sin_configurar_supabase_rechaza_con_503(self):
        self.api.SUPABASE_URL = ""
        codigo, _ = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual(codigo, 503)
        self.assertEqual(self.llamadas, [])


class SupabaseCaidoYCacheTest(Base):
    def test_supabase_caido_da_503_y_rechaza_la_accion(self):
        self.caido = True
        with contextlib.redirect_stderr(io.StringIO()):
            codigo, cuerpo = self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", self.jwt())
        self.assertEqual((codigo, cuerpo["motivo"]), (503, "supabase_no_responde"))
        self.assertEqual(self.llamadas, [])
        ev = self.eventos()
        self.assertEqual(len(ev), 1)
        self.assertEqual((ev[0]["resultado"], ev[0]["motivo"]),
                         ("rechazado", "supabase_no_responde"))
        self.assertEqual(ev[0]["uuid"], UUID_ADMIN)

    def test_supabase_caido_tambien_rechaza_lecturas_sin_cache(self):
        self.caido = True
        with contextlib.redirect_stderr(io.StringIO()):
            codigo, _ = self.pedir("GET", "/api/v1/estado", self.jwt())
        self.assertEqual(codigo, 503)
        self.assertEqual(self.llamadas, [])

    def test_las_lecturas_usan_cache_corta(self):
        token = self.jwt()
        self.pedir("GET", "/api/v1/estado", token)
        self.pedir("GET", "/api/v1/recursos", token)
        self.assertEqual(self.consultas, 1)

    def test_las_acciones_sensibles_consultan_siempre_en_vivo(self):
        token = self.jwt()
        self.pedir("GET", "/api/v1/estado", token)            # llena la cache
        base = self.consultas
        self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", token)
        self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", token)
        self.assertEqual(self.consultas, base + 2)

    def test_revocar_surte_efecto_ya_en_acciones_sensibles(self):
        token = self.jwt()
        self.assertEqual(self.pedir("GET", "/api/v1/estado", token)[0], 200)
        self.sesiones[UUID_ADMIN] = self.sesion_admin(["app.acceder"])  # revocado
        # La lectura aun puede ir con cache unos segundos; la accion no.
        codigo, _ = self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", token)
        self.assertEqual(codigo, 403)
        self.assertNotIn("expulsar", self.llamadas)


class AuditoriaTest(Base):
    def test_el_actor_sale_del_token_y_no_de_quien(self):
        token = self.jwt()
        codigo, _ = self.pedir(
            "POST", "/api/v1/expulsar?usuario=alumno1&quien=otra-persona", token)
        self.assertEqual(codigo, 200)
        ev = self.eventos()
        self.assertEqual(len(ev), 1)
        self.assertEqual(ev[0]["quien"], CORREO_ADMIN)
        self.assertEqual(ev[0]["uuid"], UUID_ADMIN)
        self.assertEqual(ev[0]["correo"], CORREO_ADMIN)
        self.assertEqual(ev[0]["resultado"], "ok")
        self.assertNotIn("otra-persona", json.dumps(ev))

    def test_quien_se_ignora_en_escritorio_reconocer_y_con_token_estatico(self):
        token = self.jwt()
        self.pedir("GET", "/api/v1/escritorio?conexion=PC-1&quien=falso", token)
        self.pedir("POST", "/api/v1/avisos/reconocer?id=1&quien=falso", token)
        # El token de servicio ya no abre escritorios (API-06): el 403 deja
        # constancia del intento, atribuido a el, y "quien" del cliente no cuenta.
        self.pedir("GET", "/api/v1/escritorio?conexion=PC-1&quien=falso", TOKEN_ESTATICO)
        quienes = [e["quien"] for e in self.eventos()]
        self.assertEqual(quienes, [CORREO_ADMIN, CORREO_ADMIN, "servicio-despliegue"])
        self.assertEqual(self.eventos()[-1]["resultado"], "rechazado")

    def test_el_rechazo_deja_uuid_correo_resultado_y_motivo(self):
        self.sesiones[UUID_ADMIN] = self.sesion_admin(["app.acceder"])
        codigo, _ = self.pedir("POST", "/api/v1/congelar?usuario=alumno1", self.jwt())
        self.assertEqual(codigo, 403)
        (ev,) = self.eventos()
        self.assertEqual(ev["accion"], "congelar")
        self.assertEqual(ev["objetivo"], "alumno1")
        self.assertEqual(ev["resultado"], "rechazado")
        self.assertEqual(ev["motivo"], "sin_permiso")
        self.assertEqual((ev["uuid"], ev["correo"]), (UUID_ADMIN, CORREO_ADMIN))

    def test_nunca_se_registra_el_token(self):
        token = self.jwt()
        self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", token)
        self.sesiones[UUID_ADMIN] = self.sesion_admin(["app.acceder"])
        self.pedir("POST", "/api/v1/readmitir?usuario=alumno1", token)
        contenido = Path(self.api.EVENTOS_RUTA).read_text(encoding="utf-8")
        self.assertNotIn(token, contenido)
        self.assertNotIn(token.split(".")[1], contenido)
        self.assertNotIn(TOKEN_ESTATICO, contenido)

    def test_jwt_con_firma_invalida_no_ensucia_la_auditoria(self):
        self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", self.jwt(aud="anon"))
        self.assertEqual(self.eventos(), [])


class RolesYTokenEstaticoTest(Base):
    def test_el_token_estatico_ya_no_es_admin(self):
        ident = self.api.identidad_token(TOKEN_ESTATICO)
        self.assertEqual(ident["rol"], "servicio")
        self.assertEqual(ident["origen"], "servicio")
        self.assertNotEqual(ident["rol"], "admin")
        # API-06: sin escritorios.observar. Con el podia pedir la URL con sesion
        # de supervisor de cualquier escritorio.
        self.assertEqual(set(ident["permisos"]),
                         {"infraestructura.consultar", "despliegue.comprobar"})
        self.assertNotIn("escritorios.observar", ident["permisos"])

    def test_el_token_estatico_conserva_solo_lo_que_usa_el_despliegue(self):
        # roles/api/tasks/main.yml: /api/v1/estado y la comprobacion de
        # escritorio, que ya no es /api/v1/escritorio (ese da 403 al servicio).
        self.assertEqual(self.pedir("GET", "/api/v1/estado", TOKEN_ESTATICO)[0], 200)
        self.assertEqual(
            self.pedir("GET", "/api/v1/comprobar-escritorio?conexion=PC-1", TOKEN_ESTATICO)[0], 200)
        self.assertEqual(
            self.pedir("GET", "/api/v1/escritorio?conexion=PC-1", TOKEN_ESTATICO)[0], 403)

    def test_el_token_estatico_no_alcanza_nada_mas(self):
        self.llamadas.clear()
        for metodo, ruta, permiso in RUTAS:
            if permiso == "infraestructura.consultar":
                continue
            with self.subTest(ruta=ruta):
                self.assertEqual(self.pedir(metodo, ruta, TOKEN_ESTATICO)[0], 403)
        self.assertEqual(self.llamadas, [])

    def test_un_alumno_no_llega_a_rutas_administrativas(self):
        alumno = self.sesion_guacamole("alumnos")
        for metodo, ruta, permiso in RUTAS:
            if permiso in ("infraestructura.consultar",):
                continue
            if permiso == "escritorios.observar":
                continue   # el alumno solo abre SU escritorio (puede_abrir_escritorio)
            with self.subTest(ruta=ruta):
                self.assertEqual(self.pedir(metodo, ruta, alumno)[0], 403)
        self.assertEqual(self.llamadas, [])

    def test_un_alumno_no_abre_el_escritorio_de_otro(self):
        self.api.CONEXIONES_USUARIO = {"PC-1": "otro", "PC-2": "u1"}
        alumno = self.sesion_guacamole("alumnos")
        self.assertEqual(self.pedir("GET", "/api/v1/escritorio?conexion=PC-1", alumno)[0], 403)
        self.assertEqual(self.pedir("GET", "/api/v1/escritorio?conexion=PC-2", alumno)[0], 200)

    def test_el_grupo_administradores_de_guacamole_da_maestro_no_admin(self):
        self.assertEqual(self.api._rol_desde_grupos("administradores"), "maestro")
        self.assertEqual(self.api._rol_desde_grupos("alumnos,administradores"), "maestro")
        self.assertEqual(self.api._rol_desde_grupos("maestros"), "maestro")
        self.assertEqual(self.api._rol_desde_grupos("alumnos"), "alumno")
        self.assertIsNone(self.api._rol_desde_grupos("invitados"))
        token = self.sesion_guacamole("administradores", usuario="guacadmin")
        ident = self.api.identidad_token(token)
        self.assertEqual((ident["rol"], ident["origen"]), ("maestro", "sesion"))

    def test_el_maestro_de_guacamole_conserva_su_comportamiento_por_rol(self):
        maestro = self.sesion_guacamole("maestros")
        for metodo, ruta, _permiso in RUTAS:
            with self.subTest(ruta=ruta):
                self.assertEqual(self.pedir(metodo, ruta, maestro)[0], 200)

    def test_la_identidad_lleva_usuario_rol_permisos_y_origen(self):
        ident = self.api.identidad_token(self.jwt())
        self.assertEqual(ident["usuario"], CORREO_ADMIN)
        self.assertEqual(ident["usuario_id"], UUID_ADMIN)
        self.assertEqual(ident["rol"], "admin")
        self.assertEqual(ident["origen"], "jwt")
        self.assertIn("sesiones.expulsar", ident["permisos"])
        sesion = self.api.identidad_token(self.sesion_guacamole("maestros"))
        self.assertEqual((sesion["usuario"], sesion["origen"]), ("u1", "sesion"))


class LimiteDeIntentosTest(Base):
    def test_un_segundo_usuario_en_la_misma_ip_no_se_bloquea(self):
        ip = "203.0.113.10"
        for i in range(5):
            self.api.registrar_fallo_login(ip, "alumno1", ahora=1000 + i)
        self.assertTrue(self.api.login_bloqueado(ip, "alumno1", ahora=1010))
        self.assertFalse(self.api.login_bloqueado(ip, "alumno2", ahora=1010))
        self.assertFalse(self.api.login_bloqueado("203.0.113.11", "alumno1", ahora=1010))
        self.assertFalse(self.api.login_bloqueado(ip, "alumno1", ahora=1000 + 5 * 60 + 5))

    def test_http_cinco_fallos_bloquean_a_la_pareja_y_no_a_la_clase(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]   # hash que no coincide
        for _ in range(4):
            codigo, _ = self.pedir("POST", "/api/v1/sesion",
                                   cuerpo={"usuario": "alumno1", "contrasena": "mala"})
            self.assertEqual(codigo, 401)
        codigo, _ = self.pedir("POST", "/api/v1/sesion",
                               cuerpo={"usuario": "alumno1", "contrasena": "mala"})
        self.assertEqual(codigo, 429)
        codigo, _ = self.pedir("POST", "/api/v1/sesion",
                               cuerpo={"usuario": "alumno1", "contrasena": "mala"})
        self.assertEqual(codigo, 429)
        codigo, _ = self.pedir("POST", "/api/v1/sesion",
                               cuerpo={"usuario": "alumno2", "contrasena": "mala"})
        self.assertEqual(codigo, 401)   # no 429: es otro usuario desde la misma IP

    def test_un_acceso_correcto_limpia_solo_a_su_pareja(self):
        ip = "203.0.113.10"
        for u in ("a", "b"):
            for i in range(3):
                self.api.registrar_fallo_login(ip, u, ahora=1000 + i)
        self.api.limpiar_fallos_login(ip, "a")
        for i in range(2):
            self.api.registrar_fallo_login(ip, "a", ahora=1010 + i)
            self.api.registrar_fallo_login(ip, "b", ahora=1010 + i)
        self.assertFalse(self.api.login_bloqueado(ip, "a", ahora=1020))
        self.assertTrue(self.api.login_bloqueado(ip, "b", ahora=1020))

    def test_el_diccionario_se_poda_por_ventana_y_tiene_maximo(self):
        self.api.LOGIN_MAX_CLAVES = 50
        for i in range(500):
            self.api.registrar_fallo_login("198.51.100.%d" % (i % 250), "u%d" % i,
                                           ahora=1000 + i * 0.01)
        self.assertLessEqual(len(self.api._intentos_login), 50)
        # Pasada la ventana, todo se poda al volver a mirar o a registrar.
        self.api.registrar_fallo_login("192.0.2.1", "nuevo", ahora=1000 + 6 * 60)
        self.api.LOGIN_MAX_CLAVES = 1
        self.api.registrar_fallo_login("192.0.2.2", "otro", ahora=1000 + 12 * 60)
        self.assertEqual(len(self.api._intentos_login), 1)


class PermisosDeSesionTest(Base):
    """API-01: las sesiones de Guacamole se autorizan por una tabla explicita."""

    def test_un_permiso_fuera_de_la_lista_del_rol_da_403_aunque_sea_maestro(self):
        maestro = {"origen": "sesion", "rol": "maestro", "usuario": "m1", "permisos": []}
        self.assertFalse(self.api.tiene_permiso(maestro, "permiso.que.no.existe"))
        self.assertFalse(self.api.tiene_permiso(maestro, "usuarios.borrar"))
        alumno = dict(maestro, rol="alumno")
        self.assertFalse(self.api.tiene_permiso(alumno, "sesiones.expulsar"))
        self.assertFalse(self.api.tiene_permiso(dict(maestro, rol=None), "infraestructura.consultar"))
        self.assertFalse(self.api.tiene_permiso(dict(maestro, rol="invitado"), "infraestructura.consultar"))

    # PLAN-MAESTRO-CIERRE.md, contrato 3, escrito como RUTAS y no como permisos:
    # asi la prueba no depende de PERMISOS_SESION, que es lo que se comprueba.
    RUTAS_DE_LECTURA = frozenset({
        ("GET", "/"), ("GET", "/api/v1/estado"), ("GET", "/api/v1/recursos"),
        ("GET", "/api/v1/servicios"), ("GET", "/api/v1/sesiones"),
        ("GET", "/api/v1/alertas"), ("GET", "/api/v1/avisos"),
        ("GET", "/api/v1/escritorio"),
    })
    RUTAS_DE_GESTION = frozenset({
        ("GET", "/api/v1/actividad"),
        ("POST", "/api/v1/expulsar"), ("POST", "/api/v1/readmitir"),
        ("POST", "/api/v1/congelar"), ("POST", "/api/v1/descongelar"),
        ("POST", "/api/v1/avisos/reconocer"),
    })

    def test_la_capacidad_de_hoy_no_se_reduce(self):
        """Para CADA ruta de PERMISO_RUTA: el maestro y el admin pueden
        exactamente lo del plan; el alumno, solo la lectura."""
        # Una ruta nueva en PERMISO_RUTA obliga a decidir aqui quien la puede.
        # (comprobar-escritorio es del token de servicio: ningun rol de sesion.)
        conocidas = (self.RUTAS_DE_LECTURA | self.RUTAS_DE_GESTION
                     | {("GET", "/api/v1/comprobar-escritorio")})
        self.assertEqual(set(self.api.PERMISO_RUTA), conocidas)
        permitidas = {"alumno": self.RUTAS_DE_LECTURA,
                      "maestro": self.RUTAS_DE_LECTURA | self.RUTAS_DE_GESTION,
                      "admin": self.RUTAS_DE_LECTURA | self.RUTAS_DE_GESTION}
        for rol, esperadas in permitidas.items():
            ident = {"origen": "sesion", "rol": rol, "usuario": "u"}
            for ruta, permiso in self.api.PERMISO_RUTA.items():
                with self.subTest(rol=rol, ruta=ruta):
                    self.assertEqual(self.api.tiene_permiso(ident, permiso),
                                     ruta in esperadas)

    def test_una_ruta_nueva_en_permiso_ruta_no_se_abre_sola_a_maestro(self):
        self.api.PERMISO_RUTA[("GET", "/api/v1/inventada")] = "inventario.consultar"
        self.api.PERMISO_RUTA[("POST", "/api/v1/inventada")] = "inventario.modificar"
        maestro = self.sesion_guacamole("maestros")
        self.assertEqual(self.pedir("GET", "/api/v1/inventada", maestro)[0], 403)
        self.assertEqual(self.pedir("POST", "/api/v1/inventada", maestro)[0], 403)

    def test_las_cinco_acciones_siguen_funcionando_para_un_maestro_habilitado(self):
        maestro = self.sesion_guacamole("maestros")
        self.llamadas.clear()
        acciones = [("GET", "/api/v1/escritorio?conexion=PC-1"),
                    ("POST", "/api/v1/expulsar?usuario=alumno1"),
                    ("POST", "/api/v1/readmitir?usuario=alumno1"),
                    ("POST", "/api/v1/congelar?usuario=alumno1"),
                    ("POST", "/api/v1/descongelar?usuario=alumno1")]
        for metodo, ruta in acciones:
            with self.subTest(ruta=ruta):
                self.assertEqual(self.pedir(metodo, ruta, maestro)[0], 200)
        self.assertEqual(self.llamadas,
                         ["escritorio", "expulsar", "readmitir", "congelar", "descongelar"])


class RevalidacionDeSesionTest(Base):
    """API-01: deshabilitar la cuenta en Guacamole quita el acceso en segundos."""

    def test_cuenta_deshabilitada_despues_de_emitir_el_token_recibe_403_en_el_siguiente_post(self):
        maestro = self.sesion_guacamole("maestros")
        self.llamadas.clear()
        self.cuenta_disabled = "1"
        codigo, cuerpo = self.pedir("POST", "/api/v1/congelar?usuario=alumno1", maestro)
        self.assertEqual(codigo, 403)
        self.assertEqual(cuerpo["motivo"], "cuenta_deshabilitada")
        self.assertEqual(self.llamadas, [])
        # El token queda invalidado: ni habilitando la cuenta de nuevo vuelve.
        self.cuenta_disabled = "0"
        self.assertEqual(self.pedir("GET", "/api/v1/estado", maestro)[0], 401)

    def test_una_cuenta_borrada_cuenta_como_deshabilitada(self):
        maestro = self.sesion_guacamole("maestros")
        self.cuenta_disabled = "ausente"
        self.assertEqual(self.pedir("POST", "/api/v1/expulsar?usuario=alumno1", maestro)[0], 403)

    def test_cuenta_deshabilitada_entre_peticiones_recibe_403_en_get_escritorio_sin_esperar_el_minuto(self):
        maestro = self.sesion_guacamole("maestros")
        self.assertEqual(self.pedir("GET", "/api/v1/escritorio?conexion=PC-1", maestro)[0], 200)
        self.llamadas.clear()
        self.cuenta_disabled = "1"
        # Sin tocar "revisada": la ultima revision es de hace un instante.
        codigo, cuerpo = self.pedir("GET", "/api/v1/escritorio?conexion=PC-1", maestro)
        self.assertEqual(codigo, 403)
        self.assertEqual(cuerpo["motivo"], "cuenta_deshabilitada")
        self.assertEqual(self.llamadas, [])   # y no se abrio ningun escritorio

    def test_get_estado_sigue_sin_revalidar_en_cada_peticion(self):
        maestro = self.sesion_guacamole("maestros")
        self.cuenta_disabled = "1"            # deshabilitada, pero /estado no mira
        for _ in range(3):
            self.assertEqual(self.pedir("GET", "/api/v1/estado", maestro)[0], 200)

    def test_las_rutas_que_revalidan_en_vivo_son_una_lista_explicita(self):
        sensibles = self.api.RUTAS_SENSIBLES
        self.assertIn(("GET", "/api/v1/escritorio"), sensibles)
        for ruta in self.api.PERMISO_RUTA:
            if ruta[0] == "POST":
                self.assertIn(ruta, sensibles, ruta)
        self.assertNotIn(("GET", "/api/v1/estado"), sensibles)

    def test_cada_post_vuelve_a_mirar_la_cuenta(self):
        maestro = self.sesion_guacamole("maestros")
        consultas = []
        base = self.api.sql
        self.api.sql = lambda c: (consultas.append(c), base(c))[1]
        for _ in range(3):
            self.pedir("POST", "/api/v1/congelar?usuario=alumno1", maestro)
        self.assertEqual(len(consultas), 3)

    def test_las_lecturas_revalidan_como_mucho_una_vez_por_minuto(self):
        maestro = self.sesion_guacamole("maestros")
        consultas = []
        base = self.api.sql
        self.api.sql = lambda c: (consultas.append(c), base(c))[1]
        for _ in range(5):
            self.assertEqual(self.pedir("GET", "/api/v1/estado", maestro)[0], 200)
        self.assertEqual(consultas, [])   # el login acaba de comprobar la cuenta
        # Pasado el minuto, la siguiente lectura mira; las demas no.
        (datos,) = self.api._sesiones_api.values()
        datos["revisada"] -= self.api.SESION_REVALIDAR_SEG + 1
        for _ in range(3):
            self.assertEqual(self.pedir("GET", "/api/v1/estado", maestro)[0], 200)
        self.assertEqual(len(consultas), 1)

    def test_una_lectura_con_la_revision_vencida_corta_a_la_cuenta_deshabilitada(self):
        maestro = self.sesion_guacamole("maestros")
        self.cuenta_disabled = "1"
        (datos,) = self.api._sesiones_api.values()
        datos["revisada"] -= self.api.SESION_REVALIDAR_SEG + 1
        self.assertEqual(self.pedir("GET", "/api/v1/estado", maestro)[0], 403)
        self.assertEqual(self.api._sesiones_api, {})

    def test_si_la_base_no_contesta_se_rechaza_pero_no_se_cierra_la_sesion(self):
        maestro = self.sesion_guacamole("maestros")
        self.api.sql = lambda _c: []
        self.assertEqual(self.pedir("POST", "/api/v1/congelar?usuario=alumno1", maestro)[0], 503)
        self.assertEqual(len(self.api._sesiones_api), 1)

    def test_no_se_baja_la_vida_de_la_sesion(self):
        self.assertEqual(self.api.SESION_VIDA_SEG, 12 * 60 * 60)


class IpClienteTest(Base):
    """API-02: la IP sale del ULTIMO elemento y solo si el peer es Caddy."""

    def ip(self, peer, cabecera):
        # Message como el de http.server: soporta varias lineas con el mismo
        # nombre. "cabecera" puede ser un texto o una lista de lineas.
        h = email.message.Message()
        lineas = [] if cabecera is None else (
            [cabecera] if isinstance(cabecera, str) else cabecera)
        for linea in lineas:
            h["X-Forwarded-For"] = linea
        falso = types.SimpleNamespace(client_address=(peer, 4000), headers=h)
        return self.api.Handler._ip_cliente(falso)

    def test_toma_el_ultimo_elemento_no_el_primero(self):
        self.assertEqual(self.ip("127.0.0.1", "6.6.6.6, 198.51.100.7, 203.0.113.9"), "203.0.113.9")
        self.assertEqual(self.ip("172.19.0.2", "203.0.113.9"), "203.0.113.9")

    def test_con_dos_cabeceras_vale_la_ultima_linea_y_no_la_del_atacante(self):
        # Dos lineas X-Forwarded-For: .get() devolveria la PRIMERA (la del
        # cliente). Cuenta el ultimo elemento de la ultima linea.
        self.assertEqual(self.ip("127.0.0.1", ["6.6.6.6", "203.0.113.9"]), "203.0.113.9")
        self.assertEqual(self.ip("127.0.0.1", ["6.6.6.6, 7.7.7.7", "8.8.8.8, 203.0.113.9"]),
                         "203.0.113.9")

    def test_solo_loopback_y_la_red_de_docker_son_de_confianza(self):
        self.assertEqual(self.ip("::1", "203.0.113.9"), "203.0.113.9")
        self.assertEqual(self.ip("172.17.0.1", "203.0.113.9"), "203.0.113.9")
        # Otros rangos privados ya no valen: se queda con la IP del peer.
        self.assertEqual(self.ip("10.0.1.5", "203.0.113.9"), "10.0.1.5")
        self.assertEqual(self.ip("192.168.1.5", "203.0.113.9"), "192.168.1.5")
        self.assertEqual(self.ip("198.51.100.20", "203.0.113.9"), "198.51.100.20")

    def test_cabecera_ausente_o_basura_cae_a_la_ip_del_peer(self):
        self.assertEqual(self.ip("127.0.0.1", None), "127.0.0.1")
        self.assertEqual(self.ip("127.0.0.1", "no-es-una-ip"), "127.0.0.1")
        self.assertEqual(self.ip("127.0.0.1", "203.0.113.9,"), "127.0.0.1")

    def test_la_red_confiable_se_puede_declarar_por_entorno(self):
        with mock.patch.dict(os.environ, {"AR_PROXY_CONFIABLE": "10.9.0.0/24"}):
            redes = self.api._redes_proxy_confiables()
        self.assertEqual([str(r) for r in redes], ["10.9.0.0/24"])

    def login(self, usuario, xff):
        con = http.client.HTTPConnection("127.0.0.1", self.servidor.server_address[1], timeout=5)
        con.request("POST", "/api/v1/sesion",
                    body=json.dumps({"usuario": usuario, "contrasena": "mala"}).encode(),
                    headers={"Content-Type": "application/json", "X-Forwarded-For": xff})
        r = con.getresponse()
        r.read()
        con.close()
        return r.status

    def test_cinco_fallos_con_un_xff_distinto_en_cada_peticion_dan_429_en_el_quinto(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]   # hash que no coincide
        # Lo que cambia el atacante va a la izquierda; Caddy pone su IP al final.
        codigos = [self.login("alumno1", "10.%d.%d.1, 203.0.113.50" % (i, i)) for i in range(5)]
        self.assertEqual(codigos, [401, 401, 401, 401, 429])
        self.assertEqual(self.login("alumno1", "172.30.9.9, 203.0.113.50"), 429)

    def test_dos_usuarios_desde_la_misma_ip_no_se_bloquean_entre_si(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]
        for _ in range(5):
            self.login("alumno1", "203.0.113.50")
        self.assertEqual(self.login("alumno1", "203.0.113.50"), 429)
        self.assertEqual(self.login("alumno2", "203.0.113.50"), 401)

    def test_otra_ip_real_no_hereda_el_bloqueo(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]
        for _ in range(5):
            self.login("alumno1", "203.0.113.50")
        self.assertEqual(self.login("alumno1", "203.0.113.51"), 401)


class AuditoriaDeLoginTest(Base):
    """API-03: el acceso, el fallo y el bloqueo dejan huella, sin secretos."""

    CONTRASENA_MALA = "esta-contrasena-no-debe-salir-en-el-log"

    def login(self, usuario, contrasena, xff="203.0.113.50"):
        con = http.client.HTTPConnection("127.0.0.1", self.servidor.server_address[1], timeout=5)
        con.request("POST", "/api/v1/sesion",
                    body=json.dumps({"usuario": usuario, "contrasena": contrasena}).encode(),
                    headers={"Content-Type": "application/json", "X-Forwarded-For": xff})
        r = con.getresponse()
        r.read()
        con.close()
        return r.status

    def test_cinco_fallos_dejan_cinco_lineas_rechazadas_sin_la_contrasena(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]
        for _ in range(5):
            self.login("alumno1", self.CONTRASENA_MALA)
        lineas = self.eventos()
        self.assertEqual(len(lineas), 5)
        for e in lineas:
            self.assertEqual((e["accion"], e["resultado"], e["motivo"]),
                             ("acceso", "rechazado", "credenciales"))
            self.assertEqual(e["quien"], "alumno1")
            self.assertEqual(e["objetivo"], "api:sesion desde 203.0.113.50")
        crudo = Path(self.api.EVENTOS_RUTA).read_text(encoding="utf-8")
        self.assertNotIn(self.CONTRASENA_MALA, crudo)
        self.assertNotIn("1" * 64, crudo)   # ni el hash guardado en la base

    def test_el_intento_bloqueado_se_registra_con_motivo_bloqueado(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]
        for _ in range(6):
            self.login("alumno1", self.CONTRASENA_MALA)
        ultimo = self.eventos()[-1]
        self.assertEqual((ultimo["accion"], ultimo["resultado"], ultimo["motivo"]),
                         ("acceso", "rechazado", "bloqueado"))
        self.assertEqual(len(self.eventos()), 6)

    def test_el_acceso_correcto_se_registra_ok_con_la_ip_saneada_y_sin_token(self):
        token = self.sesion_guacamole("maestros", usuario="maestro1")
        (e,) = self.eventos()
        self.assertEqual((e["accion"], e["resultado"], e["quien"]), ("acceso", "ok", "maestro1"))
        self.assertTrue(e["objetivo"].startswith("api:sesion desde "))
        self.assertNotIn("motivo", e)
        crudo = Path(self.api.EVENTOS_RUTA).read_text(encoding="utf-8")
        self.assertNotIn(token, crudo)
        self.assertNotIn("correcta", crudo)

    def test_una_cabecera_basura_no_mete_texto_libre_en_el_objetivo(self):
        self.fila = [["00" * 32, "11" * 32, "0", "alumnos"]]
        self.login("alumno1", "x", xff="1.2.3.4\", \"quien\":\"admin")
        (e,) = self.eventos()
        self.assertEqual(e["objetivo"], "api:sesion desde 127.0.0.1")


if __name__ == "__main__":
    unittest.main()
