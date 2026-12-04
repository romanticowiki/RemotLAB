"""Pruebas del modulo compartido autorizacion_supabase.

Usan un par de claves ES256 PROPIO generado aqui y un doble del JWKS. No tocan
el proyecto real de Supabase ni la red.
"""

import base64
import importlib.util
import json
import socket
import sys
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

import jwt
from cryptography.hazmat.primitives.asymmetric import ec

ROOT = Path(__file__).resolve().parents[2]
CANONICO = ROOT / "lambda" / "autorizacion_supabase.py"
COPIA_API = ROOT / "ansible" / "roles" / "api" / "files" / "autorizacion_supabase.py"

URL = "https://proyecto-de-prueba.supabase.co"
EMISOR = URL + "/auth/v1"
CLAVE_PUB = "sb_publishable_de_prueba"

# Token de relleno para las pruebas que NO van sobre el token, sino sobre lo que
# pasa despues (red caida, 500, perfil deshabilitado...). Tiene que tener forma
# de JWT de verdad, porque consultar_sesion descarta por forma antes de salir a
# la red: tres segmentos base64url y una cabecera que decodifica a un objeto
# JSON. Decodificado es {"alg":"ES256"} . {} . "firma-de-mentira". La firma es
# mentira a proposito: aqui no se comprueba ninguna firma.
TOKEN_FALSO = "eyJhbGciOiJFUzI1NiJ9.e30.ZmlybWEtZGUtbWVudGlyYQ"
AHORA = 1_800_000_000


def cargar():
    spec = importlib.util.spec_from_file_location("autorizacion_supabase_t", CANONICO)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


mod = cargar()


def nuevo_par():
    return ec.generate_private_key(ec.SECP256R1())


def _b64u(n):
    return base64.urlsafe_b64encode(n.to_bytes(32, "big")).rstrip(b"=").decode()


def jwk_de(privada, kid):
    """JWK construido a mano, a proposito.

    ECAlgorithm.to_jwk no acepta as_dict en PyJWT 2.3.0, que es la version de
    python3-jwt en Ubuntu 22.04 y por tanto la que corre en la EC2. Si esta
    ayuda dependiera de to_jwk, las pruebas pasarian en la maquina de
    desarrollo (PyJWT 2.15) y fallarian en el servidor, que es el peor de los
    dos mundos. Misma receta que test_api_supabase.jwk_de.
    """
    n = privada.public_key().public_numbers()
    return {"kty": "EC", "crv": "P-256", "x": _b64u(n.x), "y": _b64u(n.y),
            "kid": kid, "alg": "ES256", "use": "sig"}


def claims(**extra):
    c = {"iss": EMISOR, "aud": "authenticated", "sub": "uuid-de-prueba",
         "exp": AHORA + 3600, "iat": AHORA}
    c.update(extra)
    return {k: v for k, v in c.items() if v is not None}


def firmar(privada, kid, c=None):
    return jwt.encode(c if c is not None else claims(), privada,
                      algorithm="ES256", headers={"kid": kid})


def b64(d):
    return base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b"=").decode()


class DobleJWKS:
    """Sustituye a _descargar_jwks y cuenta las descargas."""

    def __init__(self, *claves):
        self.claves = list(claves)
        self.llamadas = 0

    def __call__(self, url, tiempo_limite=8):
        self.llamadas += 1
        return {"keys": list(self.claves)}


class Base(unittest.TestCase):
    def setUp(self):
        mod._reiniciar_jwks()
        self.priv = nuevo_par()
        self.kid = "kid-uno"
        self.jwks = DobleJWKS(jwk_de(self.priv, self.kid))
        p = mock.patch.object(mod, "_descargar_jwks", self.jwks)
        p.start()
        self.addCleanup(p.stop)
        self.addCleanup(mod._reiniciar_jwks)

    def verificar(self, token, **kw):
        return mod.verificar_firma(token, url_supabase=URL, ahora=AHORA, **kw)

    def motivo(self, token, **kw):
        with self.assertRaises(mod.ErrorAutorizacion) as cm:
            self.verificar(token, **kw)
        return cm.exception


class PruebasFirma(Base):
    def test_token_valido(self):
        c = self.verificar(firmar(self.priv, self.kid))
        self.assertEqual(c["sub"], "uuid-de-prueba")
        self.assertEqual(c["iss"], EMISOR)
        self.assertEqual(c["aud"], "authenticated")

    def test_sin_token(self):
        for vacio in (None, ""):
            e = self.motivo(vacio)
            self.assertEqual((e.motivo, e.codigo_http), ("sin_token", 401))

    def test_formato(self):
        self.assertEqual(self.motivo("no-es-un-jwt").motivo, "formato")

    def test_firma_con_otra_clave(self):
        otra = nuevo_par()
        e = self.motivo(firmar(otra, self.kid))
        self.assertEqual((e.motivo, e.codigo_http), ("firma", 401))

    def test_alg_none_nunca_se_acepta(self):
        for cab in ({"alg": "none", "typ": "JWT"},
                    {"alg": "none", "typ": "JWT", "kid": self.kid}):
            token = b64(cab) + "." + b64(claims()) + "."
            self.assertEqual(self.motivo(token).motivo, "firma")

    def test_hs256_nunca_se_acepta(self):
        # Ataque clasico: HS256 con la clave publica como secreto.
        secreto = json.dumps(jwk_de(self.priv, self.kid)["x"])
        token = jwt.encode(claims(), secreto, algorithm="HS256",
                           headers={"kid": self.kid})
        self.assertEqual(self.motivo(token).motivo, "firma")
        token2 = jwt.encode(claims(), "otro-secreto", algorithm="HS256")
        self.assertEqual(self.motivo(token2).motivo, "firma")

    def test_caducado(self):
        t = firmar(self.priv, self.kid, claims(exp=AHORA - 60))
        e = self.motivo(t)
        self.assertEqual((e.motivo, e.codigo_http), ("caducado", 401))

    def test_sin_exp_se_rechaza(self):
        t = firmar(self.priv, self.kid, claims(exp=None))
        self.assertEqual(self.motivo(t).motivo, "caducado")

    def test_emisor_incorrecto(self):
        t = firmar(self.priv, self.kid, claims(iss="https://otro.example/auth/v1"))
        self.assertEqual(self.motivo(t).motivo, "emisor")

    def test_emisor_explicito(self):
        t = firmar(self.priv, self.kid, claims(iss="https://otro.example/auth/v1"))
        self.verificar(t, emisor="https://otro.example/auth/v1")

    def test_audiencia_incorrecta(self):
        t = firmar(self.priv, self.kid, claims(aud="anon"))
        self.assertEqual(self.motivo(t).motivo, "audiencia")

    def test_sin_sub(self):
        t = firmar(self.priv, self.kid, claims(sub=None))
        self.assertEqual(self.motivo(t).motivo, "formato")

    def test_kid_desconocido_fuerza_una_recarga(self):
        self.verificar(firmar(self.priv, self.kid))      # calienta la cache
        self.assertEqual(self.jwks.llamadas, 1)
        otra = nuevo_par()
        e = self.motivo(firmar(otra, "kid-fantasma"))
        self.assertEqual(e.motivo, "firma")
        self.assertEqual(self.jwks.llamadas, 2)          # UNA recarga, no mas

    def test_kid_desconocido_no_martillea_a_supabase(self):
        self.verificar(firmar(self.priv, self.kid))
        otra = nuevo_par()
        for _ in range(5):
            self.motivo(firmar(otra, "kid-fantasma"))
        self.assertEqual(self.jwks.llamadas, 2)

    def test_primera_carga_no_se_repite(self):
        # Cache vacia: la carga inicial ya es "fresca"; no se recarga otra vez.
        self.motivo(firmar(nuevo_par(), "kid-fantasma"))
        self.assertEqual(self.jwks.llamadas, 1)

    def test_rotacion_de_claves(self):
        self.verificar(firmar(self.priv, self.kid))
        nueva = nuevo_par()
        self.jwks.claves.append(jwk_de(nueva, "kid-dos"))   # aparece tras rotar
        c = self.verificar(firmar(nueva, "kid-dos"))
        self.assertEqual(c["sub"], "uuid-de-prueba")
        self.assertEqual(self.jwks.llamadas, 2)
        self.verificar(firmar(self.priv, self.kid))          # la vieja sigue

    def test_jwks_se_reutiliza(self):
        for _ in range(3):
            self.verificar(firmar(self.priv, self.kid))
        self.assertEqual(self.jwks.llamadas, 1)

    def test_jwks_inalcanzable_es_503(self):
        def falla(url, tiempo_limite=8):
            raise mod.ErrorAutorizacion("supabase_no_responde", 503, "x")
        with mock.patch.object(mod, "_descargar_jwks", falla):
            e = self.motivo(firmar(self.priv, self.kid))
        self.assertEqual((e.motivo, e.codigo_http), ("supabase_no_responde", 503))

    def test_sin_pyjwt_rechaza_con_503(self):
        t = firmar(self.priv, self.kid)
        with mock.patch.dict(sys.modules, {"jwt": None}):
            e = self.motivo(t)
        self.assertEqual((e.motivo, e.codigo_http), ("sin_biblioteca", 503))

    def test_sin_pyjwt_autorizar_no_autoriza(self):
        t = firmar(self.priv, self.kid)
        llamadas = []
        with mock.patch.dict(sys.modules, {"jwt": None}), \
                mock.patch.object(mod, "consultar_sesion",
                                  side_effect=lambda *a, **k: llamadas.append(1)):
            with self.assertRaises(mod.ErrorAutorizacion) as cm:
                mod.autorizar(t, "infraestructura.consultar", url_supabase=URL,
                              clave_publicable=CLAVE_PUB, ahora=AHORA)
        self.assertEqual(cm.exception.motivo, "sin_biblioteca")
        self.assertEqual(llamadas, [])

    def test_error_no_contiene_el_token(self):
        t = firmar(nuevo_par(), self.kid)
        e = self.motivo(t)
        self.assertNotIn(t[:20], str(e))
        self.assertNotIn(t[:20], e.detalle)


class Respuesta:
    def __init__(self, cuerpo):
        self._c = cuerpo if isinstance(cuerpo, bytes) else json.dumps(cuerpo).encode()

    def read(self, n=-1):
        return self._c

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def fila(**extra):
    f = {"usuario_id": "b89c4d63", "correo": "a@uteq.edu.mx",
         "nombre_completo": "Admin", "habilitado": True,
         "roles": ["admin"],
         "permisos": ["app.acceder", "infraestructura.consultar"]}
    f.update(extra)
    return f


def abrir(cuerpo=None, error=None):
    if error is not None:
        return mock.patch.object(mod.urllib.request, "urlopen", side_effect=error)
    return mock.patch.object(mod.urllib.request, "urlopen",
                             return_value=Respuesta(cuerpo))


def http_error(codigo):
    return urllib.error.HTTPError(URL, codigo, "x", {}, None)


class PruebasSesion(unittest.TestCase):
    def consultar(self):
        return mod.consultar_sesion(TOKEN_FALSO, url_supabase=URL,
                                    clave_publicable=CLAVE_PUB)

    def fallo(self):
        with self.assertRaises(mod.ErrorAutorizacion) as cm:
            self.consultar()
        return cm.exception

    def test_sesion_correcta_y_peticion(self):
        with abrir([fila()]) as op:
            s = self.consultar()
        self.assertEqual(s["correo"], "a@uteq.edu.mx")
        self.assertEqual(s["roles"], ["admin"])
        self.assertIn("app.acceder", s["permisos"])
        req = op.call_args[0][0]
        self.assertEqual(req.full_url, URL + "/rest/v1/rpc/mi_sesion")
        self.assertEqual(req.get_method(), "POST")
        cab = {k.lower(): v for k, v in req.header_items()}
        self.assertEqual(cab["apikey"], CLAVE_PUB)
        self.assertEqual(cab["authorization"], "Bearer " + TOKEN_FALSO)

    def test_respuesta_vacia_sin_perfil(self):
        with abrir([]):
            e = self.fallo()
        self.assertEqual((e.motivo, e.codigo_http), ("sin_perfil", 403))

    def test_token_sin_forma_de_jwt_no_llega_a_la_red(self):
        for basura in ("basura", "a.b", "a..c", ".b.c", "a.b.", "a.b.c.d"):
            with abrir([fila()]) as op:
                with self.assertRaises(mod.ErrorAutorizacion) as cm:
                    mod.consultar_sesion(basura, url_supabase=URL,
                                         clave_publicable=CLAVE_PUB)
            self.assertEqual((cm.exception.motivo, cm.exception.codigo_http),
                             ("formato", 401), basura)
            op.assert_not_called()

    def test_token_larguisimo_no_llega_a_la_red(self):
        largo = "a." + "b" * 9000 + ".c"
        with abrir([fila()]) as op:
            with self.assertRaises(mod.ErrorAutorizacion) as cm:
                mod.consultar_sesion(largo, url_supabase=URL,
                                     clave_publicable=CLAVE_PUB)
        self.assertEqual(cm.exception.motivo, "formato")
        op.assert_not_called()

    def test_tiempo_limite_por_defecto_es_3_segundos(self):
        with abrir([fila()]) as op:
            self.consultar()
        self.assertEqual(op.call_args[1]["timeout"], 3)

    def test_deshabilitado_lleva_la_identidad_para_auditar(self):
        with abrir([fila(habilitado=False, permisos=[])]):
            e = self.fallo()
        self.assertEqual(e.sesion["correo"], "a@uteq.edu.mx")

    def test_deshabilitado(self):
        with abrir([fila(habilitado=False, permisos=[])]):
            e = self.fallo()
        self.assertEqual((e.motivo, e.codigo_http), ("deshabilitado", 403))

    def test_401_es_firma(self):
        with abrir(error=http_error(401)):
            e = self.fallo()
        self.assertEqual((e.motivo, e.codigo_http), ("firma", 401))

    def test_timeout(self):
        with abrir(error=socket.timeout()):
            e = self.fallo()
        self.assertEqual((e.motivo, e.codigo_http), ("supabase_no_responde", 503))

    def test_red_caida(self):
        with abrir(error=urllib.error.URLError("sin red")):
            e = self.fallo()
        self.assertEqual(e.motivo, "supabase_no_responde")

    def test_500_es_503(self):
        with abrir(error=http_error(500)):
            e = self.fallo()
        self.assertEqual((e.motivo, e.codigo_http), ("supabase_no_responde", 503))

    def test_respuesta_basura(self):
        with abrir(b"<html>no es json</html>"):
            e = self.fallo()
        self.assertEqual(e.motivo, "supabase_no_responde")

    def test_mensajes_no_revelan_si_existe(self):
        with abrir([]):
            a = self.fallo()
        with abrir([fila(habilitado=False)]):
            b = self.fallo()
        self.assertEqual(a.detalle, b.detalle)
        self.assertNotIn("a@uteq.edu.mx", b.detalle)


class PruebasAutorizar(Base):
    def llamar(self, permiso, token=None, **kw):
        token = token or firmar(self.priv, self.kid)
        return mod.autorizar(token, permiso, url_supabase=URL,
                             clave_publicable=CLAVE_PUB, ahora=AHORA, **kw)

    def test_permiso_presente(self):
        with abrir([fila()]):
            s = self.llamar("infraestructura.consultar")
        self.assertEqual(s["correo"], "a@uteq.edu.mx")

    def test_permiso_ausente(self):
        with abrir([fila()]):
            with self.assertRaises(mod.ErrorAutorizacion) as cm:
                self.llamar("infraestructura.encender")
        self.assertEqual((cm.exception.motivo, cm.exception.codigo_http),
                         ("sin_permiso", 403))

    def test_permiso_none_solo_identidad(self):
        with abrir([fila()]):
            self.assertTrue(self.llamar(None))

    def test_sin_app_acceder(self):
        with abrir([fila(permisos=["infraestructura.consultar"])]):
            with self.assertRaises(mod.ErrorAutorizacion) as cm:
                self.llamar("infraestructura.consultar")
        self.assertEqual(cm.exception.motivo, "sin_permiso")

    def test_firma_mala_no_llega_a_supabase(self):
        malo = firmar(nuevo_par(), self.kid)
        with abrir([fila()]) as op:
            with self.assertRaises(mod.ErrorAutorizacion) as cm:
                self.llamar("infraestructura.consultar", token=malo)
        self.assertEqual(cm.exception.motivo, "firma")
        op.assert_not_called()

    def test_sin_verificacion_local(self):
        with abrir([fila()]):
            s = self.llamar("infraestructura.consultar", token=TOKEN_FALSO,
                            verificar_local=False)
        self.assertTrue(s)

    def test_sin_cache_consulta_siempre(self):
        with abrir([fila()]) as op:
            self.llamar("infraestructura.consultar")
            self.llamar("infraestructura.consultar")
        self.assertEqual(op.call_count, 2)

    def test_con_cache_consulta_una_vez(self):
        cache = mod.CacheSesiones(ttl_seg=15)
        t = firmar(self.priv, self.kid)
        with abrir([fila()]) as op:
            self.llamar("infraestructura.consultar", token=t, cache=cache)
            self.llamar("infraestructura.consultar", token=t, cache=cache)
        self.assertEqual(op.call_count, 1)

    def test_cache_no_salta_el_permiso(self):
        cache = mod.CacheSesiones()
        t = firmar(self.priv, self.kid)
        with abrir([fila()]):
            self.llamar("infraestructura.consultar", token=t, cache=cache)
            with self.assertRaises(mod.ErrorAutorizacion):
                self.llamar("infraestructura.encender", token=t, cache=cache)

    def test_token_caducado_con_cache_no_pasa(self):
        cache = mod.CacheSesiones()
        t = firmar(self.priv, self.kid, claims(exp=AHORA + 5))
        with abrir([fila()]):
            self.llamar("infraestructura.consultar", token=t, cache=cache)
            with self.assertRaises(mod.ErrorAutorizacion) as cm:
                mod.autorizar(t, "infraestructura.consultar", url_supabase=URL,
                              clave_publicable=CLAVE_PUB, cache=cache,
                              ahora=AHORA + 10)
        self.assertEqual(cm.exception.motivo, "caducado")


class PruebasCache(unittest.TestCase):
    def test_acierto_antes_del_ttl_y_fallo_despues(self):
        c = mod.CacheSesiones(ttl_seg=15)
        c.guardar("tok", fila(), ahora=100)
        self.assertEqual(c.obtener("tok", ahora=114)["correo"], "a@uteq.edu.mx")
        self.assertIsNone(c.obtener("tok", ahora=115))
        self.assertIsNone(c.obtener("tok", ahora=100))   # ya expulsado

    def test_invalidar(self):
        c = mod.CacheSesiones()
        c.guardar("tok", fila(), ahora=100)
        c.invalidar("tok")
        self.assertIsNone(c.obtener("tok", ahora=101))

    def test_otro_token_no_acierta(self):
        c = mod.CacheSesiones()
        c.guardar("tok", fila(), ahora=100)
        self.assertIsNone(c.obtener("otro", ahora=101))

    def test_la_clave_no_es_el_token(self):
        c = mod.CacheSesiones()
        token = "eyJhbGciOiJFUzI1NiJ9.cuerpo-secreto.firma-secreta"
        c.guardar(token, fila(), ahora=100)
        for k in c._datos:
            self.assertNotEqual(k, token)
            self.assertNotIn("cuerpo-secreto", k)
            self.assertNotIn(token, repr(c._datos))

    def test_maximo(self):
        c = mod.CacheSesiones(ttl_seg=15, maximo=3)
        for i in range(10):
            c.guardar("t%d" % i, fila(), ahora=100 + i)
        self.assertLessEqual(len(c._datos), 3)
        self.assertIsNotNone(c.obtener("t9", ahora=110))

    def test_devuelve_copia(self):
        c = mod.CacheSesiones()
        c.guardar("tok", fila(), ahora=100)
        c.obtener("tok", ahora=101)["permisos"].append("x")
        self.assertNotIn("x", c.obtener("tok", ahora=101)["permisos"])


class PruebasCopias(unittest.TestCase):
    def test_copias_identicas_byte_a_byte(self):
        self.assertTrue(CANONICO.is_file())
        self.assertTrue(COPIA_API.is_file())
        self.assertEqual(CANONICO.read_bytes(), COPIA_API.read_bytes(),
                         "las copias se han separado: edita el canonico y copialo")

    def test_sin_acentos_en_el_fuente(self):
        CANONICO.read_bytes().decode("ascii")


if __name__ == "__main__":
    unittest.main()
