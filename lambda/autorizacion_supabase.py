# -----------------------------------------------------------------------------
# autorizacion_supabase.py - autorizacion con JWT de Supabase (Aula Remota AR-77)
#
# ESTE FICHERO EXISTE EN DOS COPIAS IDENTICAS BYTE A BYTE:
#   * CANONICO: aulaRemota/lambda/autorizacion_supabase.py
#       (lo recoge el zip de la Lambda con source_dir)
#   * COPIA:    aulaRemota/ansible/roles/api/files/autorizacion_supabase.py
#       (lo despliega el rol api de Ansible junto a api.py)
# Se edita SIEMPRE el canonico y se copia. La prueba
# ansible/tests/test_autorizacion_supabase.py comprueba que no se separen.
#
# Cadena completa (ver ARQUITECTURA-SUPABASE.md, secciones 4 y 6):
#   1. verificar_firma: ES256 en local con PyJWT + JWKS (opcional en la Lambda).
#   2. consultar_sesion: rpc/mi_sesion en vivo (perfil, habilitado, permisos).
#   3. autorizar: une las dos y exige el permiso. Una firma valida NO es una
#      autorizacion.
#
# Reglas de seguridad:
#   * algorithms=["ES256"] esta fijado aqui; el alg del token nunca se lee.
#   * jwt se importa de forma perezosa; si falta, se RECHAZA (503).
#   * El JWKS vive solo en memoria (la unidad corre con ProtectSystem=strict).
#   * Jamas se registra ni se devuelve el token, ni entero ni un trozo.
#   * Los errores no revelan si un usuario existe.
# -----------------------------------------------------------------------------

import base64
import hashlib
import hmac
import json
import os
import socket
import threading
import time
import urllib.error
import urllib.request

ALGORITMOS = ["ES256"]
PERMISO_ACCESO = "app.acceder"
JWKS_TTL_SEG = 600
JWKS_RECARGA_MIN_SEG = 10   # separacion minima entre recargas por kid desconocido
JWKS_TIEMPO_LIMITE = 8


class ErrorAutorizacion(Exception):
    """Fallo de autenticacion o autorizacion.

    motivo       cadena estable ("sin_token", "formato", "firma", "caducado",
                 "emisor", "audiencia", "sin_biblioteca", "supabase_no_responde",
                 "sin_perfil", "deshabilitado", "sin_permiso")
    codigo_http  401 identidad, 403 permiso, 503 no se pudo comprobar
    detalle      texto corto, sin secretos y sin el token
    sesion       identidad ya verificada (usuario_id, correo) cuando se sabe
                 quien es la persona aunque se la rechace; si no, None. Sirve
                 solo para auditar: nunca contiene el token.
    """

    def __init__(self, motivo, codigo_http, detalle="", sesion=None):
        super().__init__("%s: %s" % (motivo, detalle))
        self.motivo = motivo
        self.codigo_http = codigo_http
        self.detalle = detalle
        self.sesion = sesion


# ----------------------------------------------------------------------------
# JWKS en memoria
# ----------------------------------------------------------------------------

_jwks_lock = threading.Lock()
_jwks_estado = {"url": None, "claves": {}, "cargado": None, "recarga": None}


def _reiniciar_jwks():
    """Vacia el JWKS en memoria (pruebas)."""
    with _jwks_lock:
        _jwks_estado.update(url=None, claves={}, cargado=None, recarga=None)


def _descargar_jwks(url_jwks, tiempo_limite=JWKS_TIEMPO_LIMITE):
    """Descarga el JWKS. Devuelve el dict JSON. Lanza supabase_no_responde."""
    try:
        req = urllib.request.Request(url_jwks, method="GET",
                                     headers={"Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=tiempo_limite) as resp:
            cuerpo = resp.read(262144)
        datos = json.loads(cuerpo.decode("utf-8"))
    except (urllib.error.URLError, OSError, socket.timeout, ValueError):
        raise ErrorAutorizacion("supabase_no_responde", 503,
                                "no se pudo obtener el JWKS")
    if not isinstance(datos, dict) or not isinstance(datos.get("keys"), list):
        raise ErrorAutorizacion("supabase_no_responde", 503, "JWKS invalido")
    return datos


def _cargar_claves(url_supabase, ECAlgorithm):
    """Descarga y convierte el JWKS. Devuelve {kid: clave publica}."""
    url_jwks = url_supabase.rstrip("/") + "/auth/v1/.well-known/jwks.json"
    datos = _descargar_jwks(url_jwks)
    claves = {}
    for jwk in datos["keys"]:
        if not isinstance(jwk, dict):
            continue
        kid = jwk.get("kid")
        if not kid or jwk.get("kty") != "EC" or jwk.get("crv") != "P-256":
            continue
        try:
            claves[kid] = ECAlgorithm.from_jwk(json.dumps(jwk))
        except Exception:
            continue
    return claves


def _clave_para_kid(kid, url_supabase, ECAlgorithm, ahora_mono):
    """Devuelve la clave del kid. Recarga UNA vez si es desconocido."""
    with _jwks_lock:
        est = _jwks_estado
        if est["url"] != url_supabase:
            est.update(url=url_supabase, claves={}, cargado=None, recarga=None)
        recien_cargado = False
        caducado = (est["cargado"] is None
                    or ahora_mono - est["cargado"] > JWKS_TTL_SEG)
        if caducado:
            est["claves"] = _cargar_claves(url_supabase, ECAlgorithm)
            est["cargado"] = ahora_mono
            recien_cargado = True
        if kid in est["claves"]:
            return est["claves"][kid]
        # kid desconocido: una recarga (rotacion de claves), con freno para que
        # un atacante no pueda usar kids al azar para castigar a Supabase.
        puede = (not recien_cargado
                 and (est["recarga"] is None
                      or ahora_mono - est["recarga"] >= JWKS_RECARGA_MIN_SEG))
        if puede:
            est["recarga"] = ahora_mono
            est["claves"] = _cargar_claves(url_supabase, ECAlgorithm)
            est["cargado"] = ahora_mono
        return est["claves"].get(kid)


# ----------------------------------------------------------------------------
# 1. Firma
# ----------------------------------------------------------------------------

def _aud_ok(aud, esperada):
    if isinstance(aud, str):
        return aud == esperada
    if isinstance(aud, (list, tuple)):
        return esperada in aud
    return False


def verificar_firma(token, *, url_supabase, emisor=None,
                    audiencia="authenticated", ahora=None):
    """Verifica un JWT ES256 en local. Devuelve los claims o lanza."""
    if not token or not isinstance(token, str):
        raise ErrorAutorizacion("sin_token", 401, "falta el token")
    try:  # importacion perezosa: sin biblioteca se RECHAZA, nunca se acepta
        import jwt
        from jwt.algorithms import ECAlgorithm
    except Exception:
        raise ErrorAutorizacion("sin_biblioteca", 503,
                                "falta PyJWT o cryptography")

    if len(token) > 8192 or token.count(".") != 2:
        raise ErrorAutorizacion("formato", 401, "token mal formado")
    try:
        cabecera = jwt.get_unverified_header(token)
    except Exception:
        raise ErrorAutorizacion("formato", 401, "token mal formado")
    kid = cabecera.get("kid") if isinstance(cabecera, dict) else None
    # Solo se usa el kid para elegir clave. El alg NO se lee: lo impone
    # ALGORITMOS. alg=none o HS256 caen en "firma" mas abajo.
    if not isinstance(kid, str) or not kid:
        raise ErrorAutorizacion("firma", 401, "firma no valida")

    clave = _clave_para_kid(kid, url_supabase, ECAlgorithm, time.monotonic())
    if clave is None:
        raise ErrorAutorizacion("firma", 401, "firma no valida")

    try:
        claims = jwt.decode(
            token, clave, algorithms=list(ALGORITMOS),
            options={"verify_exp": False, "verify_aud": False,
                     "verify_iss": False, "verify_nbf": False,
                     "verify_iat": False, "verify_sub": False,
                     "verify_signature": True})
    except Exception:
        raise ErrorAutorizacion("firma", 401, "firma no valida")
    if not isinstance(claims, dict):
        raise ErrorAutorizacion("firma", 401, "firma no valida")

    ahora = time.time() if ahora is None else ahora
    exp = claims.get("exp")
    if isinstance(exp, bool) or not isinstance(exp, (int, float)):
        raise ErrorAutorizacion("caducado", 401, "token sin caducidad")
    if exp <= ahora:
        raise ErrorAutorizacion("caducado", 401, "token caducado")
    nbf = claims.get("nbf")
    if isinstance(nbf, (int, float)) and not isinstance(nbf, bool) \
            and nbf > ahora + 10:
        raise ErrorAutorizacion("caducado", 401, "token aun no valido")

    esperado = emisor if emisor else url_supabase.rstrip("/") + "/auth/v1"
    if claims.get("iss") != esperado:
        raise ErrorAutorizacion("emisor", 401, "emisor no esperado")
    if not _aud_ok(claims.get("aud"), audiencia):
        raise ErrorAutorizacion("audiencia", 401, "audiencia no esperada")
    sub = claims.get("sub")
    if not isinstance(sub, str) or not sub:
        raise ErrorAutorizacion("formato", 401, "token sin sujeto")
    return claims


# ----------------------------------------------------------------------------
# 2. Sesion en vivo
# ----------------------------------------------------------------------------

def _copia(sesion):
    return {k: (list(v) if isinstance(v, list) else v) for k, v in sesion.items()}


def _lista_texto(valor):
    if not isinstance(valor, list):
        return []
    return [x for x in valor if isinstance(x, str)]


_BASE64URL = frozenset(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")


def _segmento_base64url(seg):
    """Bytes del segmento si es base64url valido (sin relleno), o None."""
    if not seg or not _BASE64URL.issuperset(seg) or len(seg) % 4 == 1:
        return None
    try:
        return base64.urlsafe_b64decode(seg + "=" * (-len(seg) % 4))
    except (ValueError, TypeError):
        return None


def forma_de_jwt(token):
    """True si la cadena tiene forma de JWT: tres segmentos base64url no
    vacios, un tamano razonable y una cabecera que decodifica a un objeto JSON.
    NO dice que sea valido (no mira la firma): solo descarta lo que no puede
    serlo sin gastar red. Es el unico filtro que se puede aplicar gratis antes
    de ocupar un hueco de la concurrencia reservada de la Lambda."""
    if not isinstance(token, str) or len(token) > 8192:
        return False
    segmentos = token.split(".")
    if len(segmentos) != 3:
        return False
    cabecera = _segmento_base64url(segmentos[0])
    if cabecera is None:
        return False
    if _segmento_base64url(segmentos[1]) is None             or _segmento_base64url(segmentos[2]) is None:
        return False
    try:
        return isinstance(json.loads(cabecera.decode("utf-8")), dict)
    except ValueError:  # incluye UnicodeDecodeError
        return False


def consultar_sesion(token, *, url_supabase, clave_publicable, tiempo_limite=3):
    """POST rpc/mi_sesion con el JWT de la persona. Devuelve la sesion."""
    if not token or not isinstance(token, str):
        raise ErrorAutorizacion("sin_token", 401, "falta el token")
    # Sin red: una cadena sin forma de JWT no puede ser valida, y llamar a
    # Supabase con basura dejaria ocupar la concurrencia reservada de la Lambda
    # (misma comprobacion que verificar_firma).
    if not forma_de_jwt(token):
        raise ErrorAutorizacion("formato", 401, "token mal formado")
    url = url_supabase.rstrip("/") + "/rest/v1/rpc/mi_sesion"
    req = urllib.request.Request(
        url, data=b"{}", method="POST",
        headers={"apikey": clave_publicable,
                 "Authorization": "Bearer " + token,
                 "Content-Type": "application/json",
                 "Accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=tiempo_limite) as resp:
            cuerpo = resp.read(262144)
    except urllib.error.HTTPError as e:
        if e.code == 401:
            raise ErrorAutorizacion("firma", 401, "Supabase rechazo el token")
        if e.code == 403:
            raise ErrorAutorizacion("sin_perfil", 403, "sin acceso")
        raise ErrorAutorizacion("supabase_no_responde", 503,
                                "Supabase respondio HTTP %d" % e.code)
    except (urllib.error.URLError, OSError, socket.timeout):
        raise ErrorAutorizacion("supabase_no_responde", 503,
                                "no se pudo consultar Supabase")
    try:
        datos = json.loads(cuerpo.decode("utf-8"))
    except ValueError:
        raise ErrorAutorizacion("supabase_no_responde", 503,
                                "respuesta ilegible de Supabase")

    if isinstance(datos, list):
        fila = datos[0] if datos else None
    else:
        fila = datos
    if not isinstance(fila, dict) or not fila:
        raise ErrorAutorizacion("sin_perfil", 403, "sin acceso")
    if fila.get("habilitado") is not True:
        raise ErrorAutorizacion(
            "deshabilitado", 403, "sin acceso",
            sesion={"usuario_id": fila.get("usuario_id"),
                    "correo": fila.get("correo")})
    return {
        "usuario_id": fila.get("usuario_id"),
        "correo": fila.get("correo"),
        "nombre_completo": fila.get("nombre_completo"),
        "habilitado": True,
        "roles": _lista_texto(fila.get("roles")),
        "permisos": _lista_texto(fila.get("permisos")),
    }


# ----------------------------------------------------------------------------
# Cache (solo para lecturas)
# ----------------------------------------------------------------------------

class CacheSesiones:
    """Cache con TTL. La clave es un HMAC del token, nunca el token."""

    def __init__(self, ttl_seg=15, maximo=64):
        self._ttl = ttl_seg
        self._maximo = maximo
        self._sal = os.urandom(32)   # por instancia: el hash no es reversible
        self._datos = {}             # clave -> (caduca, sesion)
        self._lock = threading.Lock()

    def _clave(self, token):
        return hmac.new(self._sal, token.encode("utf-8"),
                        hashlib.sha256).hexdigest()

    def obtener(self, token, ahora=None):
        ahora = time.time() if ahora is None else ahora
        clave = self._clave(token)
        with self._lock:
            par = self._datos.get(clave)
            if par is None:
                return None
            if ahora >= par[0]:
                del self._datos[clave]
                return None
            return _copia(par[1])

    def guardar(self, token, sesion, ahora=None):
        ahora = time.time() if ahora is None else ahora
        with self._lock:
            if len(self._datos) >= self._maximo:
                for k in [k for k, (c, _) in self._datos.items() if c <= ahora]:
                    del self._datos[k]
            while len(self._datos) >= self._maximo:
                self._datos.pop(min(self._datos, key=lambda k: self._datos[k][0]))
            self._datos[self._clave(token)] = (ahora + self._ttl, _copia(sesion))

    def invalidar(self, token):
        with self._lock:
            self._datos.pop(self._clave(token), None)


# ----------------------------------------------------------------------------
# 3. Cadena completa
# ----------------------------------------------------------------------------

def autorizar(token, permiso, *, url_supabase, clave_publicable,
              verificar_local=True, cache=None, ahora=None):
    """Firma, sesion, habilitado y permiso. Devuelve la sesion o lanza.

    permiso=None solo comprueba identidad y app.acceder. Con cache=None no se
    cachea nada (acciones sensibles).
    """
    if not token or not isinstance(token, str):
        raise ErrorAutorizacion("sin_token", 401, "falta el token")
    if verificar_local:
        verificar_firma(token, url_supabase=url_supabase, ahora=ahora)
    sesion = cache.obtener(token, ahora=ahora) if cache is not None else None
    if sesion is None:
        sesion = consultar_sesion(token, url_supabase=url_supabase,
                                  clave_publicable=clave_publicable)
        if cache is not None:
            cache.guardar(token, sesion, ahora=ahora)
    if not sesion.get("habilitado"):
        raise ErrorAutorizacion("deshabilitado", 403, "sin acceso",
                                sesion=sesion)
    permisos = sesion.get("permisos") or []
    if PERMISO_ACCESO not in permisos:
        raise ErrorAutorizacion("sin_permiso", 403, "falta " + PERMISO_ACCESO,
                                sesion=sesion)
    if permiso is not None and permiso not in permisos:
        raise ErrorAutorizacion("sin_permiso", 403, "falta " + permiso,
                                sesion=sesion)
    return sesion
