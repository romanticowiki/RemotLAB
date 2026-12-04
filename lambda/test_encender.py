"""
Pruebas de la Lambda de encendido con JWT de Supabase.

Nada de esto toca AWS ni Supabase: boto3 es un doble, y Supabase es un doble de
urllib que valida los JWT con un par ES256 generado aqui (como haria PostgREST)
y contesta con el perfil de una tabla de usuarios de prueba.
"""
import base64
import importlib.util
import json
import os
import sys
import time
import types
import unittest
import urllib.error
from pathlib import Path

try:
    import jwt
    from cryptography.hazmat.primitives.asymmetric import ec
except Exception:  # pragma: no cover
    jwt = None

DIR = Path(__file__).resolve().parent
URL = "https://proyecto-prueba.supabase.co"
CLAVE = "sb_publishable_prueba"
EMISOR = URL + "/auth/v1"
KID = "kid-prueba"
TOKEN_ESTATICO = "token-estatico-viejo"

PERMISOS_ADMIN = [
    "app.acceder",
    "infraestructura.consultar",
    "infraestructura.encender",
    "infraestructura.apagar",
    "infraestructura.reiniciar",
]

UUID_ANA = "11111111-1111-1111-1111-111111111111"
UUID_BETO = "22222222-2222-2222-2222-222222222222"
UUID_OFF = "33333333-3333-3333-3333-333333333333"
UUID_SIN_PERFIL = "44444444-4444-4444-4444-444444444444"


class ClientErrorFalso(Exception):
    def __init__(self, codigo):
        self.response = {"Error": {"Code": codigo}}


class Ec2Falso:
    """Doble de boto3 ec2. Los cambios de estado son los que haria AWS."""

    def __init__(self, estado="running", falla=None):
        self.estado = estado
        self.falla = falla
        self.llamadas = []

    def _falla(self, nombre):
        if self.falla == nombre:
            raise ClientErrorFalso("UnauthorizedOperation")

    def describe_instances(self, *, InstanceIds):
        self.llamadas.append(("estado", InstanceIds))
        return {"Reservations": [{"Instances": [{
            "State": {"Name": self.estado},
            "PublicIpAddress": "203.0.113.10",
        }]}]}

    def start_instances(self, *, InstanceIds):
        self.llamadas.append(("encender", InstanceIds))
        self._falla("encender")
        self.estado = "pending"

    def stop_instances(self, *, InstanceIds):
        self.llamadas.append(("apagar", InstanceIds))
        self._falla("apagar")
        self.estado = "stopping"

    def reboot_instances(self, *, InstanceIds):
        self.llamadas.append(("reiniciar", InstanceIds))
        self._falla("reiniciar")

    def acciones(self):
        """Llamadas que NO son de solo lectura."""
        return [x for x in self.llamadas if x[0] != "estado"]


def cargar_lambda():
    boto3 = types.ModuleType("boto3")
    boto3.client = lambda _servicio: Ec2Falso()
    botocore = types.ModuleType("botocore")
    excepciones = types.ModuleType("botocore.exceptions")
    excepciones.ClientError = ClientErrorFalso

    previos = {n: sys.modules.get(n)
               for n in ("boto3", "botocore", "botocore.exceptions")}
    sys.modules["boto3"] = boto3
    sys.modules["botocore"] = botocore
    sys.modules["botocore.exceptions"] = excepciones
    os.environ["AR_INSTANCIA_ID"] = "i-prueba"
    os.environ["AR_SUPABASE_URL"] = URL
    os.environ["AR_SUPABASE_CLAVE_PUBLICABLE"] = CLAVE
    # Aunque el entorno aun tuviera el token viejo, no debe abrir nada.
    os.environ["AR_TOKEN"] = TOKEN_ESTATICO
    if str(DIR) not in sys.path:
        sys.path.insert(0, str(DIR))
    try:
        spec = importlib.util.spec_from_file_location(
            "lambda_encender_prueba", DIR / "encender.py")
        modulo = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(modulo)
    finally:
        for n, previo in previos.items():
            if previo is None:
                sys.modules.pop(n, None)
            else:
                sys.modules[n] = previo
    return modulo


class Respuesta:
    def __init__(self, cuerpo):
        self._cuerpo = cuerpo

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    def read(self, _n=-1):
        return self._cuerpo


class SupabaseFalso:
    """Hace de PostgREST: valida el JWT y contesta rpc/mi_sesion."""

    def __init__(self, clave_publica):
        self.clave_publica = clave_publica
        self.peticiones = []
        self.caido = False
        self.http = None          # fuerza un codigo HTTP
        self.basura = False       # respuesta no JSON
        self.perfiles = {}

    def perfil(self, uuid, correo, permisos, habilitado=True):
        self.perfiles[uuid] = {
            "usuario_id": uuid, "correo": correo,
            "nombre_completo": "Prueba " + correo,
            "habilitado": habilitado, "roles": ["admin"],
            "permisos": list(permisos),
        }

    def urlopen(self, req, timeout=None):
        self.peticiones.append(req)
        if self.caido:
            raise urllib.error.URLError("sin red")
        if self.http:
            raise urllib.error.HTTPError(req.full_url, self.http, "x", {}, None)
        if self.basura:
            return Respuesta(b"<html>")
        autorizacion = req.get_header("Authorization") or ""
        token = autorizacion[len("Bearer "):]
        try:
            claims = jwt.decode(token, self.clave_publica,
                                algorithms=["ES256"], audience="authenticated",
                                issuer=EMISOR)
        except Exception:
            raise urllib.error.HTTPError(req.full_url, 401, "JWT", {}, None)
        fila = self.perfiles.get(claims["sub"])
        return Respuesta(json.dumps([fila] if fila else []).encode())


@unittest.skipIf(jwt is None, "hace falta PyJWT y cryptography para generar JWT")
class PruebaBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lam = cargar_lambda()
        cls.autz = cls.lam.autz
        cls.privada = ec.generate_private_key(ec.SECP256R1())
        cls.otra_privada = ec.generate_private_key(ec.SECP256R1())

    def setUp(self):
        self.supabase = SupabaseFalso(self.privada.public_key())
        self.supabase.perfil(UUID_ANA, "ana@uteq.edu.mx", PERMISOS_ADMIN)
        self.supabase.perfil(UUID_BETO, "beto@uteq.edu.mx", ["app.acceder"])
        self.supabase.perfil(UUID_OFF, "off@uteq.edu.mx", PERMISOS_ADMIN,
                             habilitado=False)
        self._urlopen = self.autz.urllib.request.urlopen
        self.autz.urllib.request.urlopen = self.supabase.urlopen
        self.ec2 = Ec2Falso()
        self._ec2_previo = self.lam.ec2
        self.lam.ec2 = self.ec2
        self._cfg = (self.lam.URL_SUPABASE, self.lam.CLAVE_PUBLICABLE)

    def tearDown(self):
        self.autz.urllib.request.urlopen = self._urlopen
        self.lam.ec2 = self._ec2_previo
        self.lam.URL_SUPABASE, self.lam.CLAVE_PUBLICABLE = self._cfg

    # ayudantes -------------------------------------------------------------
    def jwt(self, sub=UUID_ANA, exp_en=3600, clave=None, **extra):
        ahora = int(time.time())
        claims = {"sub": sub, "aud": "authenticated", "iss": EMISOR,
                  "iat": ahora, "exp": ahora + exp_en}
        claims.update(extra)
        return jwt.encode(claims, clave or self.privada, algorithm="ES256",
                          headers={"kid": KID})

    def evento(self, accion, token=None, cuerpo=None, base64_=False,
               cabeceras=None):
        datos = {"accion": accion}
        datos.update(cuerpo or {})
        bruto = json.dumps(datos)
        if base64_:
            bruto = base64.b64encode(bruto.encode()).decode()
        h = {"Content-Type": "application/json"}
        if token is not None:
            h["Authorization"] = "Bearer " + token
        h.update(cabeceras or {})
        return {"headers": h, "body": bruto, "isBase64Encoded": base64_,
                "requestContext": {"requestId": "req-123"}}

    def invocar(self, accion, token="auto", estado=None, **kw):
        if estado is not None:
            self.ec2.estado = estado
        if token == "auto":
            token = self.jwt()
        r = self.lam.lambda_handler(self.evento(accion, token, **kw), None)
        return r["statusCode"], json.loads(r["body"])


# -----------------------------------------------------------------------------
class AccionesConPermisoTest(PruebaBase):
    def test_estado_consulta_sin_cambiar_la_instancia(self):
        codigo, cuerpo = self.invocar("estado")
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["estado"], "running")
        self.assertEqual(self.ec2.llamadas, [("estado", ["i-prueba"])])

    def test_encender_arranca_una_instancia_detenida(self):
        codigo, cuerpo = self.invocar("encender", estado="stopped")
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["estado"], "pending")
        self.assertEqual(self.ec2.acciones(), [("encender", ["i-prueba"])])

    def test_apagar_confirmado_detiene_una_instancia_encendida(self):
        codigo, cuerpo = self.invocar("apagar", cuerpo={"confirmado": True})
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["estado"], "stopping")
        self.assertEqual(self.ec2.acciones(), [("apagar", ["i-prueba"])])

    def test_reiniciar_confirmado_reinicia_una_instancia_encendida(self):
        codigo, cuerpo = self.invocar("reiniciar", cuerpo={"confirmado": True})
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["operacion"], "reiniciando")
        self.assertEqual(cuerpo["listo_en_seg"], 120)
        self.assertEqual(self.ec2.acciones(), [("reiniciar", ["i-prueba"])])

    def test_apagar_es_idempotente_si_ya_esta_detenida(self):
        codigo, cuerpo = self.invocar("apagar", estado="stopped",
                                      cuerpo={"confirmado": True})
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["estado"], "stopped")
        self.assertEqual(self.ec2.acciones(), [])

    def test_reiniciar_rechaza_una_instancia_detenida(self):
        codigo, cuerpo = self.invocar("reiniciar", estado="stopped",
                                      cuerpo={"confirmado": True})
        self.assertEqual(codigo, 409)
        self.assertIn("encendido", cuerpo["mensaje"])
        self.assertEqual(self.ec2.acciones(), [])

    def test_accion_invalida_con_sesion_enumera_las_validas(self):
        codigo, cuerpo = self.invocar("borrar")
        self.assertEqual(codigo, 400)
        self.assertEqual(cuerpo["validas"],
                         ["estado", "encender", "apagar", "reiniciar"])
        self.assertEqual(self.ec2.llamadas, [])

    def test_error_de_aws_al_actuar_es_502(self):
        self.ec2.falla = "encender"
        codigo, cuerpo = self.invocar("encender", estado="stopped")
        self.assertEqual(codigo, 502)
        self.assertEqual(cuerpo["detalle"], "UnauthorizedOperation")


class PermisosTest(PruebaBase):
    """Cada accion sin su permiso: 403 y EC2 ni se consulta."""

    def sin(self, quitar):
        self.supabase.perfil(
            UUID_BETO, "beto@uteq.edu.mx",
            [p for p in PERMISOS_ADMIN if p != quitar])
        return self.jwt(sub=UUID_BETO)

    def prueba_sin_permiso(self, accion, permiso, estado, extra=None):
        codigo, cuerpo = self.invocar(accion, token=self.sin(permiso),
                                      estado=estado, cuerpo=extra)
        self.assertEqual(codigo, 403)
        # Sin motivo: el 403 no cuenta el estado de la cuenta. Ver el comentario
        # de encender.py y test_jwt_valido_sin_perfil_es_403_y_no_dice_si_existe.
        self.assertEqual(cuerpo, {"error": "Sin permiso"})
        # El permiso se comprueba ANTES de preguntar a EC2.
        self.assertEqual(self.ec2.llamadas, [])

    def test_estado_sin_permiso(self):
        self.prueba_sin_permiso("estado", "infraestructura.consultar", "running")

    def test_encender_sin_permiso(self):
        self.prueba_sin_permiso("encender", "infraestructura.encender", "stopped")

    def test_apagar_sin_permiso_aunque_venga_confirmado(self):
        self.prueba_sin_permiso("apagar", "infraestructura.apagar", "running",
                                {"confirmado": True})

    def test_reiniciar_sin_permiso_aunque_venga_confirmado(self):
        self.prueba_sin_permiso("reiniciar", "infraestructura.reiniciar",
                                "running", {"confirmado": True})

    def test_un_permiso_ajeno_no_sirve_para_otra_accion(self):
        # beto solo puede consultar; con eso no enciende.
        self.supabase.perfil(UUID_BETO, "beto@uteq.edu.mx",
                             ["app.acceder", "infraestructura.consultar"])
        token = self.jwt(sub=UUID_BETO)
        self.assertEqual(self.invocar("estado", token=token)[0], 200)
        self.assertEqual(
            self.invocar("encender", token=token, estado="stopped")[0], 403)
        self.assertEqual(self.ec2.acciones(), [])

    def test_sin_app_acceder_no_hay_acceso_aunque_tenga_el_permiso(self):
        self.supabase.perfil(UUID_BETO, "beto@uteq.edu.mx",
                             ["infraestructura.consultar"])
        codigo, _ = self.invocar("estado", token=self.jwt(sub=UUID_BETO))
        self.assertEqual(codigo, 403)
        self.assertEqual(self.ec2.llamadas, [])

    def test_usuario_deshabilitado_es_403_aunque_el_jwt_siga_vigente(self):
        codigo, cuerpo = self.invocar("encender", token=self.jwt(sub=UUID_OFF),
                                      estado="stopped")
        self.assertEqual(codigo, 403)
        self.assertEqual(self.ec2.llamadas, [])

    def test_jwt_valido_sin_perfil_es_403_y_no_dice_si_existe(self):
        codigo, cuerpo = self.invocar("estado",
                                      token=self.jwt(sub=UUID_SIN_PERFIL))
        deshabilitado = self.invocar("estado", token=self.jwt(sub=UUID_OFF))
        self.assertEqual(codigo, 403)
        # Mismo cuerpo para "no existe" y "deshabilitado".
        self.assertEqual((codigo, cuerpo), deshabilitado)

    def test_la_revocacion_es_inmediata_no_hay_cache(self):
        token = self.jwt()
        self.assertEqual(self.invocar("estado", token=token)[0], 200)
        self.supabase.perfil(UUID_ANA, "ana@uteq.edu.mx", PERMISOS_ADMIN,
                             habilitado=False)
        self.assertEqual(self.invocar("estado", token=token)[0], 403)
        self.assertEqual(len(self.supabase.peticiones), 2)


class IdentidadTest(PruebaBase):
    def test_sin_cabecera_es_401_y_no_se_llama_a_supabase(self):
        codigo, cuerpo = self.invocar("encender", token=None, estado="stopped")
        self.assertEqual(codigo, 401)
        self.assertEqual(cuerpo, {"error": "No autorizado"})
        self.assertEqual(self.supabase.peticiones, [])
        self.assertEqual(self.ec2.llamadas, [])

    def test_esquema_distinto_de_bearer_es_401(self):
        evento = self.evento("estado", None,
                             cabeceras={"Authorization": "Basic abc"})
        r = self.lam.lambda_handler(evento, None)
        self.assertEqual(r["statusCode"], 401)
        self.assertEqual(self.supabase.peticiones, [])

    def test_cabecera_authorization_sin_importar_mayusculas(self):
        evento = self.evento("estado", None,
                             cabeceras={"authorization": "bearer " + self.jwt()})
        self.assertEqual(self.lam.lambda_handler(evento, None)["statusCode"], 200)

    def test_jwt_caducado_es_401(self):
        codigo, cuerpo = self.invocar("encender", token=self.jwt(exp_en=-60),
                                      estado="stopped")
        self.assertEqual(codigo, 401)
        self.assertEqual(cuerpo, {"error": "No autorizado"})
        self.assertEqual(self.ec2.llamadas, [])

    def test_jwt_manipulado_es_401(self):
        cabecera, carga, firma = self.jwt(sub=UUID_BETO).split(".")
        relleno = "=" * (-len(carga) % 4)
        claims = json.loads(base64.urlsafe_b64decode(carga + relleno))
        claims["sub"] = UUID_ANA   # intenta hacerse pasar por la admin
        nueva = base64.urlsafe_b64encode(
            json.dumps(claims).encode()).decode().rstrip("=")
        codigo, _ = self.invocar("encender",
                                 token=".".join([cabecera, nueva, firma]),
                                 estado="stopped")
        self.assertEqual(codigo, 401)
        self.assertEqual(self.ec2.llamadas, [])

    def test_jwt_firmado_con_otra_clave_es_401(self):
        codigo, _ = self.invocar("encender",
                                 token=self.jwt(clave=self.otra_privada),
                                 estado="stopped")
        self.assertEqual(codigo, 401)
        self.assertEqual(self.ec2.llamadas, [])

    def test_jwt_con_otra_audiencia_o_emisor_es_401(self):
        for extra in ({"aud": "otra"}, {"iss": "https://falso.example/auth/v1"}):
            codigo, _ = self.invocar("estado", token=self.jwt(**extra))
            self.assertEqual(codigo, 401, extra)
        self.assertEqual(self.ec2.llamadas, [])

    def test_alg_none_es_401(self):
        def b64(d):
            return base64.urlsafe_b64encode(
                json.dumps(d).encode()).decode().rstrip("=")
        token = "%s.%s." % (
            b64({"alg": "none", "typ": "JWT", "kid": KID}),
            b64({"sub": UUID_ANA, "aud": "authenticated", "iss": EMISOR,
                 "exp": int(time.time()) + 3600}))
        codigo, _ = self.invocar("encender", token=token, estado="stopped")
        self.assertEqual(codigo, 401)
        self.assertEqual(self.ec2.llamadas, [])

    def test_accion_desconocida_sin_sesion_es_401_no_400(self):
        codigo, cuerpo = self.invocar("borrar", token=None)
        self.assertEqual(codigo, 401)
        self.assertNotIn("validas", cuerpo)

    def test_el_token_estatico_ya_no_abre_nada(self):
        # Ni en la cabecera vieja, ni en el cuerpo, ni como Bearer.
        intentos = [
            self.evento("encender", None,
                        cabeceras={"X-Auth-Token": TOKEN_ESTATICO}),
            self.evento("encender", None, cuerpo={"token": TOKEN_ESTATICO}),
            self.evento("encender", TOKEN_ESTATICO),
        ]
        for ev in intentos:
            self.ec2.estado = "stopped"
            r = self.lam.lambda_handler(ev, None)
            self.assertEqual(r["statusCode"], 401)
        self.assertEqual(self.ec2.llamadas, [])


class SupabaseCaidoTest(PruebaBase):
    def comprobar_no_se_toca_ec2(self, accion, cuerpo=None, motivo=None):
        codigo, resp = self.invocar(accion, estado="stopped"
                                    if accion == "encender" else "running",
                                    cuerpo=cuerpo)
        self.assertEqual(codigo, 503, accion)
        self.assertEqual(resp["error"], "No se pudo comprobar la autorizacion",
                         accion)
        # El 503 habla del estado de NUESTRA infraestructura, no del token, asi
        # que el motivo si se devuelve.
        self.assertIn("motivo", resp, accion)
        if motivo is not None:
            self.assertEqual(resp["motivo"], motivo, accion)
        self.assertEqual(self.ec2.llamadas, [], accion)

    def test_el_503_dice_el_motivo_para_que_la_app_lo_distinga(self):
        """Contrato con la app movil.

        ApiError.supabaseCaido (nucleo.dart) mira motivo ==
        supabase_no_responde. Sin ese campo la app culparia al servidor de un
        fallo del servicio de cuentas, y le diria al administrador que el
        laboratorio no responde cuando el laboratorio esta bien.
        """
        self.supabase.caido = True
        self.comprobar_no_se_toca_ec2("encender",
                                      motivo="supabase_no_responde")

    def test_sin_configuracion_dice_su_propio_motivo(self):
        self.lam.URL_SUPABASE = ""
        self.comprobar_no_se_toca_ec2("estado", motivo="sin_configuracion")

    def test_sin_red_es_503_en_todas_las_acciones(self):
        self.supabase.caido = True
        for accion in ("estado", "encender"):
            self.comprobar_no_se_toca_ec2(accion)
        for accion in ("apagar", "reiniciar"):
            self.comprobar_no_se_toca_ec2(accion, {"confirmado": True})

    def test_supabase_con_error_500_es_503(self):
        self.supabase.http = 500
        self.comprobar_no_se_toca_ec2("encender")

    def test_respuesta_ilegible_es_503(self):
        self.supabase.basura = True
        self.comprobar_no_se_toca_ec2("encender")

    def test_sin_configuracion_es_503_y_no_llama_a_supabase(self):
        self.lam.URL_SUPABASE = ""
        self.comprobar_no_se_toca_ec2("encender")
        self.assertEqual(self.supabase.peticiones, [])

    def test_fallo_inesperado_al_autorizar_rechaza(self):
        def explota(*_a, **_k):
            raise RuntimeError("inesperado")
        self.autz.urllib.request.urlopen = explota
        with self.assertLogs("ar.encender", level="ERROR"):
            self.comprobar_no_se_toca_ec2("encender")


class ConfirmacionTest(PruebaBase):
    def test_apagar_sin_confirmar_se_rechaza_y_no_toca_ec2(self):
        codigo, cuerpo = self.invocar("apagar")
        self.assertEqual(codigo, 400)
        self.assertTrue(cuerpo["requiere_confirmacion"])
        self.assertEqual(self.ec2.llamadas, [])

    def test_reiniciar_sin_confirmar_se_rechaza_y_no_toca_ec2(self):
        codigo, cuerpo = self.invocar("reiniciar")
        self.assertEqual(codigo, 400)
        self.assertEqual(self.ec2.llamadas, [])

    def test_solo_el_booleano_true_confirma(self):
        for valor in (False, "true", 1, "si", None, [True]):
            codigo, _ = self.invocar("apagar", cuerpo={"confirmado": valor})
            self.assertEqual(codigo, 400, repr(valor))
        self.assertEqual(self.ec2.llamadas, [])

    def test_encender_y_estado_no_piden_confirmacion(self):
        self.assertEqual(self.invocar("estado")[0], 200)
        self.assertEqual(self.invocar("encender", estado="stopped")[0], 200)


class EstadosTransitoriosTest(PruebaBase):
    def test_encender_mientras_se_apaga_es_409_y_no_arranca(self):
        for estado in ("stopping", "shutting-down"):
            codigo, cuerpo = self.invocar("encender", estado=estado)
            self.assertEqual(codigo, 409, estado)
            self.assertIn("Reintenta", cuerpo["mensaje"])
        self.assertEqual(self.ec2.acciones(), [])

    def test_encender_mientras_arranca_no_es_error_ni_vuelve_a_arrancar(self):
        codigo, cuerpo = self.invocar("encender", estado="pending")
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["estado"], "pending")
        self.assertEqual(self.ec2.acciones(), [])

    def test_apagar_mientras_se_apaga_es_200_sin_nueva_orden(self):
        codigo, cuerpo = self.invocar("apagar", estado="stopping",
                                      cuerpo={"confirmado": True})
        self.assertEqual(codigo, 200)
        self.assertEqual(self.ec2.acciones(), [])

    def test_apagar_o_reiniciar_en_estado_transitorio_se_rechaza(self):
        for estado in ("pending", "shutting-down", "terminated"):
            for accion in ("apagar", "reiniciar"):
                codigo, _ = self.invocar(accion, estado=estado,
                                         cuerpo={"confirmado": True})
                self.assertEqual(codigo, 409, (accion, estado))
        self.assertEqual(self.ec2.acciones(), [])

    def test_encender_en_estado_desconocido_se_rechaza(self):
        codigo, _ = self.invocar("encender", estado="terminated")
        self.assertEqual(codigo, 409)
        self.assertEqual(self.ec2.acciones(), [])


class DuplicadosTest(PruebaBase):
    def test_encender_dos_veces_solo_arranca_una(self):
        self.ec2.estado = "stopped"
        token = self.jwt()
        primero = self.invocar("encender", token=token)
        segundo = self.invocar("encender", token=token)
        self.assertEqual(primero[0], 200)
        self.assertEqual(segundo[0], 200)
        self.assertEqual(self.ec2.acciones(), [("encender", ["i-prueba"])])

    def test_apagar_dos_veces_solo_detiene_una(self):
        cuerpo = {"confirmado": True}
        self.assertEqual(self.invocar("apagar", cuerpo=cuerpo)[0], 200)
        self.assertEqual(self.invocar("apagar", cuerpo=cuerpo)[0], 200)
        self.assertEqual(self.ec2.acciones(), [("apagar", ["i-prueba"])])


class CuerpoYInstanciaTest(PruebaBase):
    def test_cuerpo_en_base64_se_decodifica(self):
        codigo, cuerpo = self.invocar("encender", estado="stopped",
                                      base64_=True)
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["estado"], "pending")
        self.assertEqual(self.ec2.acciones(), [("encender", ["i-prueba"])])

    def test_confirmacion_tambien_viaja_en_base64(self):
        codigo, _ = self.invocar("apagar", base64_=True,
                                 cuerpo={"confirmado": True})
        self.assertEqual(codigo, 200)
        self.assertEqual(self.ec2.acciones(), [("apagar", ["i-prueba"])])

    def test_base64_corrupto_no_cae_en_la_accion_por_defecto(self):
        ev = self.evento("encender", self.jwt())
        ev["body"], ev["isBase64Encoded"] = "%%%no-es-base64%%%", True
        self.ec2.estado = "stopped"
        r = self.lam.lambda_handler(ev, None)
        # Sin accion legible solo se consulta el estado: no se enciende.
        self.assertEqual(r["statusCode"], 200)
        self.assertEqual(self.ec2.acciones(), [])

    def test_el_cliente_no_puede_elegir_otra_instancia(self):
        extra = {"instancia": "i-ajena", "InstanceIds": ["i-ajena"],
                 "instance_id": "i-ajena", "confirmado": True}
        for accion, estado in (("estado", "running"), ("encender", "stopped"),
                               ("apagar", "running"), ("reiniciar", "running")):
            self.ec2.llamadas.clear()
            self.invocar(accion, estado=estado, cuerpo=extra)
            self.assertTrue(self.ec2.llamadas, accion)
            for _nombre, ids in self.ec2.llamadas:
                self.assertEqual(ids, ["i-prueba"], accion)


class AuditoriaTest(PruebaBase):
    def test_registra_uuid_correo_accion_resultado_y_solicitud(self):
        token = self.jwt()
        with self.assertLogs("ar.encender", level="INFO") as cap:
            self.invocar("encender", token=token, estado="stopped")
        lineas = [json.loads(m.split(":", 2)[2]) for m in cap.output]
        self.assertEqual(len(lineas), 1)
        self.assertEqual(lineas[0]["usuario_id"], UUID_ANA)
        self.assertEqual(lineas[0]["correo"], "ana@uteq.edu.mx")
        self.assertEqual(lineas[0]["accion"], "encender")
        self.assertEqual(lineas[0]["resultado"], "encendiendo")
        self.assertEqual(lineas[0]["codigo"], 200)
        self.assertEqual(lineas[0]["solicitud"], "req-123")

    def test_usa_el_id_de_solicitud_del_contexto_de_lambda(self):
        contexto = types.SimpleNamespace(aws_request_id="ctx-999")
        with self.assertLogs("ar.encender", level="INFO") as cap:
            self.lam.lambda_handler(self.evento("estado", self.jwt()), contexto)
        self.assertIn("ctx-999", cap.output[0])

    def test_registra_tambien_los_rechazos_sin_el_token(self):
        token = self.jwt(sub=UUID_BETO)
        self.supabase.perfil(UUID_BETO, "beto@uteq.edu.mx", ["app.acceder"])
        with self.assertLogs("ar.encender", level="INFO") as cap:
            self.invocar("encender", token=token, estado="stopped")
            self.invocar("estado", token=self.jwt(exp_en=-5))
        todo = "\n".join(cap.output)
        self.assertIn("sin_permiso", todo)
        self.assertIn("firma", todo)

    def test_el_token_nunca_aparece_en_logs_ni_respuestas(self):
        token = self.jwt()
        firma = token.split(".")[2]
        respuestas = []
        with self.assertLogs("ar.encender", level="INFO") as cap:
            respuestas.append(self.lam.lambda_handler(
                self.evento("apagar", token, cuerpo={"confirmado": True}), None))
            respuestas.append(self.lam.lambda_handler(
                self.evento("estado", token[:-4] + "AAAA"), None))
            self.supabase.caido = True
            respuestas.append(self.lam.lambda_handler(
                self.evento("estado", token), None))
        salida = "\n".join(cap.output) + json.dumps(respuestas)
        self.assertNotIn(token, salida)
        self.assertNotIn(firma, salida)
        self.assertNotIn(token.split(".")[1], salida)

    def test_el_rechazo_por_permiso_deja_uuid_y_correo_sin_el_token(self):
        token = self.jwt(sub=UUID_BETO)   # beto solo tiene app.acceder
        with self.assertLogs("ar.encender", level="INFO") as cap:
            codigo, cuerpo = self.invocar("encender", token=token,
                                          estado="stopped")
        self.assertEqual((codigo, cuerpo), (403, {"error": "Sin permiso"}))
        linea = json.loads(cap.output[0].split(":", 2)[2])
        self.assertEqual(linea["resultado"], "sin_permiso")
        self.assertEqual(linea["usuario_id"], UUID_BETO)
        self.assertEqual(linea["correo"], "beto@uteq.edu.mx")
        self.assertNotIn(token, "\n".join(cap.output))

    def test_el_rechazo_por_deshabilitado_deja_uuid_y_correo(self):
        with self.assertLogs("ar.encender", level="INFO") as cap:
            codigo, _ = self.invocar("estado", token=self.jwt(sub=UUID_OFF))
        self.assertEqual(codigo, 403)
        linea = json.loads(cap.output[0].split(":", 2)[2])
        self.assertEqual(linea["resultado"], "deshabilitado")
        self.assertEqual(linea["usuario_id"], UUID_OFF)
        self.assertEqual(linea["correo"], "off@uteq.edu.mx")

    def test_accion_larguisima_no_llega_entera_al_registro(self):
        basura = "x" * 100000
        with self.assertLogs("ar.encender", level="INFO") as cap:
            self.invocar(basura, token=None)
            self.invocar(basura)   # con sesion valida
        salida = "\n".join(cap.output)
        self.assertNotIn("x" * 33, salida)
        for m in cap.output:
            linea = json.loads(m.split(":", 2)[2])
            self.assertEqual(linea["accion"], "desconocida")

    def test_accion_larguisima_sigue_dando_el_mismo_400_con_sesion(self):
        codigo, cuerpo = self.invocar("x" * 100000)
        self.assertEqual(codigo, 400)
        self.assertEqual(cuerpo["validas"], self.lam.ACCIONES_VALIDAS)

    def test_token_sin_forma_de_jwt_no_llega_a_supabase(self):
        for basura in ("basura", "a.b", "a..c", "a.b.c.d", "x" * 9000):
            codigo, _ = self.invocar("estado", token=basura)
            self.assertEqual(codigo, 401, basura[:10])
        self.assertEqual(self.supabase.peticiones, [])


class MetodoHttpTest(PruebaBase):
    """API-08: solo POST. Lo demas es 405 antes de tocar nada."""

    def con_metodo(self, metodo, accion="encender", token="auto", **kw):
        if token == "auto":
            token = self.jwt()
        ev = self.evento(accion, token, **kw)
        ev["requestContext"]["http"] = {"method": metodo}
        r = self.lam.lambda_handler(ev, None)
        return r["statusCode"], json.loads(r["body"]), r

    def test_get_a_la_function_url_es_405_y_no_llama_a_ec2(self):
        self.ec2.estado = "stopped"
        codigo, cuerpo, r = self.con_metodo("GET")
        self.assertEqual(codigo, 405)
        self.assertEqual(r["headers"]["Allow"], "POST")
        # Ni EC2 ni Supabase: el metodo se rechaza antes que todo.
        self.assertEqual(self.ec2.llamadas, [])
        self.assertEqual(self.supabase.peticiones, [])

    def test_put_delete_patch_y_head_tampoco_actuan(self):
        for metodo in ("PUT", "DELETE", "PATCH", "HEAD", "OPTIONS", "get"):
            self.ec2.estado = "running"
            codigo, _, _ = self.con_metodo(
                metodo, accion="apagar", cuerpo={"confirmado": True})
            self.assertEqual(codigo, 405, metodo)
        self.assertEqual(self.ec2.llamadas, [])
        self.assertEqual(self.supabase.peticiones, [])

    def test_post_sigue_funcionando(self):
        self.ec2.estado = "stopped"
        codigo, cuerpo, _ = self.con_metodo("POST")
        self.assertEqual(codigo, 200)
        self.assertEqual(self.ec2.acciones(), [("encender", ["i-prueba"])])

    def test_el_405_se_audita_sin_el_token(self):
        token = self.jwt()
        with self.assertLogs("ar.encender", level="INFO") as capt:
            self.con_metodo("GET", token=token)
        lineas = [json.loads(m.split(":", 2)[2]) for m in capt.output]
        self.assertEqual(len(lineas), 1)
        self.assertEqual(lineas[0]["resultado"], "metodo_no_permitido")
        self.assertEqual(lineas[0]["codigo"], 405)
        self.assertEqual(lineas[0]["solicitud"], "req-123")
        self.assertNotIn(token, " ".join(capt.output))


class RechazoAntesDeConsumirTrabajoTest(PruebaBase):
    """NUB-07: sin credencial con forma valida no hay red ni EC2."""

    def test_sin_cabecera_o_con_basura_no_toca_supabase_ni_ec2(self):
        for token in (None, "", "basura", "a.b", "a..c", "a.b.c.d",
                      "x" * 9000):
            codigo, _ = self.invocar("encender", token=token, estado="stopped")
            self.assertEqual(codigo, 401, str(token)[:10])
        self.assertEqual(self.supabase.peticiones, [])
        self.assertEqual(self.ec2.llamadas, [])

    def test_el_rechazo_por_forma_se_audita_con_su_motivo(self):
        with self.assertLogs("ar.encender", level="INFO") as capt:
            self.invocar("encender", token="a.b")
            self.invocar("encender", token=None)
        motivos = [json.loads(m.split(":", 2)[2])["resultado"]
                   for m in capt.output]
        self.assertEqual(motivos, ["formato", "sin_token"])

    def test_jwt_con_forma_pero_falso_llega_a_supabase_y_no_a_ec2(self):
        # El limite que no se puede evitar en el codigo: esto SI gasta una
        # consulta. Se fija para que nadie crea que el filtro de forma basta.
        # Un JWT bien formado, firmado con una clave ajena: pasa el filtro de
        # forma (no es basura) y solo Supabase puede decir que es falso.
        falso = self.jwt(clave=self.otra_privada)
        codigo, _ = self.invocar("encender", token=falso, estado="stopped")
        self.assertEqual(codigo, 401)
        self.assertEqual(len(self.supabase.peticiones), 1)
        self.assertEqual(self.ec2.llamadas, [])


def _b64u(texto):
    return base64.urlsafe_b64encode(texto.encode()).decode().rstrip("=")


_CAB = _b64u('{"alg":"ES256","kid":"k"}')
_CUERPO = _b64u('{"sub":"x"}')

# Cada forma de basura por separado: ninguna debe costar una peticion a Supabase.
BASURA_DE_JWT = {
    "solo espacios y puntos": " . . ",
    "a.b.c (alfabeto valido, no es JSON)": "a.b.c",
    "bytes nulos": "\x00\x00.\x00.\x00",
    "alfabeto valido, cabecera no JSON": "aaaa.bbbb.cccc",
    "cabecera JSON pero no objeto": _b64u("[]") + "." + _CUERPO + ".firma",
    "cabecera con relleno '='": _CAB + "==." + _CUERPO + ".firma",
    "cabecera con caracteres fuera de base64url": "e+/=." + _CUERPO + ".firma",
    "cuerpo con espacio": _CAB + ".pay load.firma",
    "firma con caracteres no base64url": _CAB + "." + _CUERPO + ".fi$rma",
    "firma con salto de linea": _CAB + "." + _CUERPO + ".fir\nma",
    "longitud base64 imposible (5 mod 4 = 1)": _CAB + "." + _CUERPO + ".falso",
    "cabecera con UTF-8 invalido": "_w." + _CUERPO + ".firma",
}


class FormaDeJwtTest(PruebaBase):
    """B2: forma_de_jwt exige base64url y una cabecera JSON, sin red."""

    def test_un_jwt_real_tiene_forma(self):
        self.assertTrue(self.autz.forma_de_jwt(self.jwt()))

    def test_cada_basura_es_rechazada_por_forma_de_jwt(self):
        for nombre, token in BASURA_DE_JWT.items():
            with self.subTest(nombre):
                self.assertFalse(self.autz.forma_de_jwt(token))

    def test_cada_basura_por_el_handler_da_401_formato_con_cero_peticiones(self):
        for nombre, token in BASURA_DE_JWT.items():
            with self.subTest(nombre):
                self.supabase.peticiones.clear()
                codigo, _ = self.invocar("encender", token=token,
                                         estado="stopped")
                self.assertEqual(codigo, 401)
                self.assertEqual(self.supabase.peticiones, [])
                self.assertEqual(self.ec2.llamadas, [])

    def test_cada_basura_por_consultar_sesion_da_formato_con_cero_peticiones(self):
        for nombre, token in BASURA_DE_JWT.items():
            with self.subTest(nombre):
                self.supabase.peticiones.clear()
                with self.assertRaises(self.autz.ErrorAutorizacion) as cm:
                    self.autz.consultar_sesion(
                        token, url_supabase=URL, clave_publicable=CLAVE)
                self.assertEqual(cm.exception.motivo, "formato")
                self.assertEqual(self.supabase.peticiones, [])


class DosCompuertasPorSeparadoTest(PruebaBase):
    """B3: la forma se comprueba en DOS sitios a proposito (defensa en
    profundidad). Cada prueba ejercita UNA compuerta con la otra anulada, de
    modo que quitar una sola hace fallar una sola."""

    def test_compuerta_del_handler_corta_antes_de_autorizar(self):
        # Se sustituye autorizar (y con ella consultar_sesion): si el handler
        # no filtra por su cuenta, la basura llega aqui y la prueba falla.
        llegadas = []

        def autorizar_espia(token, permiso, **kw):
            llegadas.append(token)
            raise AssertionError("la basura paso la compuerta del handler")

        original = self.autz.autorizar
        self.autz.autorizar = autorizar_espia
        try:
            for nombre, token in BASURA_DE_JWT.items():
                with self.subTest(nombre):
                    codigo, _ = self.invocar("encender", token=token,
                                             estado="stopped")
                    self.assertEqual(codigo, 401)
        finally:
            self.autz.autorizar = original
        self.assertEqual(llegadas, [])
        self.assertEqual(self.ec2.llamadas, [])

    def test_compuerta_de_consultar_sesion_corta_aunque_se_la_llame_directa(self):
        # Se llama a consultar_sesion SIN pasar por el handler: es la unica
        # compuerta que queda en pie. Si se borra, la basura llega a urlopen.
        for nombre, token in BASURA_DE_JWT.items():
            with self.subTest(nombre):
                self.supabase.peticiones.clear()
                with self.assertRaises(self.autz.ErrorAutorizacion) as cm:
                    self.autz.consultar_sesion(
                        token, url_supabase=URL, clave_publicable=CLAVE)
                self.assertEqual((cm.exception.motivo, cm.exception.codigo_http),
                                 ("formato", 401))
                self.assertEqual(self.supabase.peticiones, [])

    def test_compuerta_de_autorizar_con_verificar_local_false_es_la_de_consultar(self):
        # El camino real del handler: autorizar(verificar_local=False) no mira
        # la firma, asi que aqui solo protege la compuerta de consultar_sesion.
        for nombre, token in BASURA_DE_JWT.items():
            with self.subTest(nombre):
                self.supabase.peticiones.clear()
                with self.assertRaises(self.autz.ErrorAutorizacion):
                    self.autz.autorizar(
                        token, None, url_supabase=URL, clave_publicable=CLAVE,
                        verificar_local=False, cache=None)
                self.assertEqual(self.supabase.peticiones, [])


if __name__ == "__main__":
    unittest.main()
