#!/usr/bin/env python3
"""
API de supervision de Aula Remota.

Expone en solo-lectura lo que la app movil necesita: recursos del servidor,
estado de los servicios, sesiones activas y alertas derivadas.

POR QUE SIN DEPENDENCIAS
------------------------
Usa unicamente la biblioteca estandar de Python 3. Nada de FastAPI, Flask ni
pip. Tres motivos:

  1. La instancia es t3.micro (1 GiB). Instalar un framework con sus
     dependencias compiladas consume memoria y tiempo de arranque que aqui
     hacen falta para los escritorios.
  2. Cero superficie de suministro: no hay paquetes de terceros que auditar
     ni que se rompan al actualizar.
  3. Ubuntu 22.04 ya trae Python 3.10. El rol no instala nada.

SEGURIDAD
---------
  - Todo endpoint salvo /salud exige "Authorization: Bearer <token>".
  - La comparacion del token es en tiempo constante (hmac.compare_digest).
  - Tres clases de portador (ver ARQUITECTURA-SUPABASE.md, secciones 5 y 7):
      * JWT de Supabase (tres partes separadas por punto): es la UNICA via de
        administrador. Se verifica en local (ES256) y se autoriza en vivo con
        rpc/mi_sesion; cada ruta exige su permiso.
      * Token de sesion opaco (POST /api/v1/sesion): maestro o alumno de
        Guacamole. El grupo "administradores" da maestro, nunca admin.
      * Token estatico AR_API_TOKEN: rol de SERVICIO con ambito minimo (solo
        lo que comprueba el despliegue de Ansible). Ya no es administrador.
  - La auditoria atribuye cada accion a la identidad autenticada. El
    parametro "quien" del cliente se ignora.
  - No devuelve contrasenas, ni llaves, ni el contenido de la base.

  - Los endpoints de metricas son de SOLO LECTURA: ninguno reinicia, borra ni
    modifica nada.

  - LA EXCEPCION, y hay que tenerla presente: /api/v1/escritorio pide a
    Guacamole una sesion en nombre del usuario "supervisor" y devuelve la URL
    ya autenticada. Eso convierte el token de la API en la llave para ver
    cualquier escritorio del laboratorio.
    Se acota de dos formas:
      * "supervisor" NO es guacadmin. Solo tiene permiso READ sobre las
        conexiones: no puede crear usuarios, ni cambiar contrasenas, ni tocar
        la configuracion de Guacamole.
      * La contrasena de guacadmin nunca sale de la instancia. La app no la
        conoce ni la necesita.
    Aun asi, mientras el puerto viaje en claro esto es lo mas sensible que
    expone la API. Es la razon de peso para ponerla detras del proxy TLS en
    cuanto se pueda.
"""

import base64
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import shutil
import socket
import sqlite3
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque
from datetime import datetime, time as hora_del_dia, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from zoneinfo import ZoneInfo

HOST = os.environ.get("AR_API_HOST", "127.0.0.1")
PORT = int(os.environ.get("AR_API_PORT", "8000"))
TOKEN = os.environ.get("AR_API_TOKEN", "")
LIMITE_SESIONES = int(os.environ.get("AR_LIMITE_SESIONES", "4"))

# Supabase Auth. Todo esto es PUBLICO por diseno (la clave publicable va hasta
# en el APK); no hay ningun secreto aqui. Sin URL o sin clave la autenticacion
# por JWT queda desactivada y se RECHAZA (503): nunca se acepta por omision.
SUPABASE_URL = os.environ.get("AR_SUPABASE_URL", "")
SUPABASE_CLAVE_PUBLICABLE = os.environ.get("AR_SUPABASE_CLAVE_PUBLICABLE", "")
SUPABASE_EMISOR = os.environ.get("AR_SUPABASE_EMISOR", "")
SUPABASE_AUDIENCIA = os.environ.get("AR_SUPABASE_AUDIENCIA", "authenticated")
# Las lecturas pueden reutilizar la autorizacion unos segundos; las acciones
# sensibles NUNCA (se consulta en vivo para que revocar surta efecto ya).
JWT_CACHE_TTL_SEG = 15

# Ambito del token estatico. Solo las dos comprobaciones de despliegue de
# roles/api/tasks/main.yml: leer /api/v1/estado y comprobar que la API sabe
# llegar a un escritorio (/api/v1/comprobar-escritorio). NO tiene
# escritorios.observar: con ese permiso el token del despliegue podia pedir la
# URL con la sesion de supervisor ya iniciada de CUALQUIER escritorio, y cada
# despliegue dejaba un "acceso" falso en la auditoria. "despliegue.comprobar"
# no lo tiene ninguna otra identidad ni lo concede PERMISOS_SESION.
PERMISOS_SERVICIO = ("infraestructura.consultar", "despliegue.comprobar")
ACTOR_SERVICIO = "servicio-despliegue"
BASE_GUAC = os.environ.get("AR_MYSQL_DATABASE", "guacamole_db")

# Guacamole. INTERNA es por donde la API le habla (loopback del host, porque el
# contenedor publica 8080). PUERTO_PUBLICO es el que tiene que usar el telefono;
# el nombre de host NO se configura: se toma de la cabecera Host de la peticion,
# asi la misma imagen sirve en cualquier instancia sin tocar variables.
GUAC_INTERNA = os.environ.get("AR_GUAC_INTERNA", "http://127.0.0.1:8080/guacamole")
GUAC_PUERTO_PUBLICO = os.environ.get("AR_GUAC_PUERTO_PUBLICO", "8080")
GUAC_URL_PUBLICA = os.environ.get("AR_GUAC_URL_PUBLICA", "")
GUAC_USUARIO = os.environ.get("AR_GUAC_USUARIO", "supervisor")
GUAC_PASSWORD = os.environ.get("AR_GUAC_PASSWORD", "")
PROXY_CONTENEDOR = os.environ.get("AR_PROXY_CONTENEDOR", "nginx_proxy")
EVENTOS_RUTA = os.environ.get(
    "AR_EVENTOS_RUTA", "/var/log/aula-remota/eventos.jsonl")

# Historial de avisos (SQLite). Vive en /var/lib y no en /var/log ni /tmp: es
# estado que la API necesita releer tras reiniciar, no un registro que rote.
# El directorio lo crea el rol de Ansible (la unit solo deja escribir ahi) y
# esta en el disco raiz, que persiste cuando la instancia se para y arranca a
# las 22:30.
AVISOS_DB = os.environ.get(
    "AR_AVISOS_DB", "/var/lib/aula-remota/avisos.db")
# Poda del historial: se borran los avisos RESUELTOS con mas de estos dias y,
# ademas, se conservan como mucho estas filas resueltas (las mas recientes).
# Los pendientes nunca se podan.
AVISOS_RETENCION_DIAS = int(os.environ.get("AR_AVISOS_RETENCION_DIAS", "90"))
AVISOS_MAX_RESUELTOS = int(os.environ.get("AR_AVISOS_MAX_RESUELTOS", "2000"))

# Configuracion del apagado que escribe el rol apagado a partir de SUS
# variables: es la unica fuente de verdad. Este fichero es estatico y no puede
# interpolar variables de Ansible, asi que la lee en cada peticion.
APAGADO_CONFIG = os.environ.get(
    "AR_APAGADO_CONFIG", "/etc/aula-remota/apagado.json")

# Umbrales. Por encima de "atencion" el estado global deja de ser Operativo.
UMBRAL = {"cpu_warn": 80, "cpu_crit": 92, "ram_warn": 80, "ram_crit": 92,
          "disco_warn": 80, "disco_crit": 92}

# Vocabulario cerrado por el requerimiento AR-77. Mantenerlo centralizado
# evita que un endpoint nuevo invente otra grafia y rompa la auditoria.
ACCIONES_EVENTO = frozenset((
    "acceso", "salida", "observar", "controlar", "expulsar", "congelar",
    "reconocer",
))
_eventos_lock = threading.Lock()   # solo serializa las ESCRITURAS del fichero

# Techo de coste de las lecturas del estado (API-04). El panel sondea cada 10 s
# y con la unit en MemoryMax=96M cada proceso hijo cuenta contra ese limite.
#  - ESTADO_CACHE_SEG: dentro de esta ventana una segunda peticion recibe la
#    misma respuesta, marcada como "desde_cache" y con su edad. Es corta a
#    proposito: una cache larga mostraria como actual un estado que ya cambio.
#  - TIMEOUT_LECTURA_SEG: tope de CADA subproceso de lectura. Con cinco como
#    maximo por peticion el peor caso es de 15 s y solo si todo se cuelga a la
#    vez; no se acumula porque el calculo es de uno en uno (ver estado_completo).
#  - ESTADO_PLAZO_SEG: plazo GLOBAL de todo el calculo (API-04, ronda 2). El
#    tope por lectura no basta: cinco lecturas colgadas suman 15 s y el cliente
#    movil corta a los 12 (app_movil/lib/nucleo.dart, `int segundos = 12`), asi
#    que el usuario no veia nada. Con 9 s quedan 3 s de margen para lo que el
#    plazo no cubre: el historial de avisos en SQLite (hasta 5 s de espera si
#    esta ocupado, ver _avisos_conectar), serializar y el viaje por nginx/TLS
#    hasta el telefono. Cada lectura recibe min(su tope, lo que quede del
#    plazo); lo que no llega se reporta ausente y la respuesta se declara
#    "incompleto". NO se cachea (ver estado_completo).
#  - CUPO_COSTOSO: calculos caros simultaneos. Por encima, 503 en vez de
#    apilar procesos hijos.
ESTADO_CACHE_SEG = 3.0
ESTADO_PLAZO_SEG = 9.0
TIMEOUT_LECTURA_SEG = 3
CUPO_COSTOSO = 4
_cupo_costoso = threading.BoundedSemaphore(CUPO_COSTOSO)

# Plazo del calculo del estado EN CURSO en este hilo: "fin" (monotonic) y
# "cortes", cuantas lecturas se saltaron o se acortaron por culpa del plazo.
# Fuera de un calculo de estado no hay "fin" y nada cambia.
_plazo = threading.local()


def _restante():
    """Segundos que quedan del plazo del estado, o None si no hay plazo."""
    fin = getattr(_plazo, "fin", None)
    return None if fin is None else fin - time.monotonic()


def _anotar_corte():
    _plazo.cortes = getattr(_plazo, "cortes", 0) + 1


def _cortes():
    return getattr(_plazo, "cortes", 0)


def _tope_lectura(timeout):
    """
    Tope efectivo de una lectura: el pedido, recortado a lo que quede del plazo.
    None = no queda tiempo: no se lanza la lectura. Sin plazo activo devuelve el
    tope pedido tal cual.
    """
    restante = _restante()
    if restante is None:
        return timeout
    if restante <= 0.05:
        _anotar_corte()
        return None
    return min(timeout, restante)

# Identidad de la peticion en curso (un hilo por conexion). La rellena el
# Handler al autenticar y registrar_evento la lee para anadir uuid y correo a
# cada linea de auditoria sin tener que pasarla por todas las funciones.
_contexto = threading.local()

# Sesiones de la app. El token fijo sigue siendo valido para no romper a los
# clientes actuales; los tokens de usuario viven solo en memoria y desaparecen
# al reiniciar el servicio.
SESION_VIDA_SEG = 12 * 60 * 60
# La cuenta de Guacamole se vuelve a mirar (disabled) en cada POST y, en las
# lecturas, como mucho una vez por minuto y token. No se acorta la vida del
# token: cerrarle la sesion a un maestro a media clase no resuelve nada.
SESION_REVALIDAR_SEG = 60
_sesiones_api = {}
_sesiones_api_lock = threading.Lock()

# Cinco credenciales fallidas de la PAREJA (ip, usuario) dentro de cinco
# minutos bloquean nuevos intentos de ESA pareja hasta que venza la ventana.
# Detras del NAT de la UTEQ toda la clase comparte IP: contar solo por IP
# dejaba a todos fuera por las contrasenas mal escritas de uno.
# El diccionario esta acotado: se poda por ventana y nunca pasa de
# LOGIN_MAX_CLAVES parejas (si se llena, cae la pareja con el intento mas viejo).
LOGIN_VENTANA_SEG = 5 * 60
LOGIN_MAX_FALLOS = 5
LOGIN_MAX_CLAVES = 4096
_intentos_login = {}
_intentos_login_lock = threading.Lock()


# ---------------------------------------------------------------- utilidades

def sh(cmd, timeout=8):
    """Ejecuta un comando y devuelve stdout, o cadena vacia si falla."""
    try:
        r = subprocess.run(cmd, shell=True, capture_output=True,
                           text=True, timeout=timeout)
        return r.stdout.strip() if r.returncode == 0 else ""
    except Exception:
        return ""


def _correr(args, timeout=None):
    """
    Lanza un comando (lista, sin shell) y devuelve (codigo, stdout, stderr), o
    None si no se pudo ni ejecutar o se paso del tiempo.

    A diferencia de sh() NO confunde "fallo" con "salida vacia": quien la llama
    sabe cuando no pudo leer el dato y lo deja AUSENTE en la respuesta, en vez
    de inventarse un cero o un "no existe".

    Respeta el plazo global del estado: recibe como mucho lo que queda de el.
    """
    timeout = _tope_lectura(
        TIMEOUT_LECTURA_SEG if timeout is None else timeout)
    if timeout is None:
        return None
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired:
        if _restante() is not None:
            _anotar_corte()   # lectura colgada dentro de un calculo de estado
        return None
    except Exception:
        return None


def registrar_evento(quien, accion, objetivo, motivo=None, resultado="ok"):
    """
    Anade una linea JSON de auditoria sin registrar tokens ni claves.

    Ademas de lo de siempre lleva "resultado" ("ok" o "rechazado") y, si la
    peticion viene de un JWT de Supabase, el "uuid" y el "correo" de la
    persona, tomados de la identidad autenticada (no del cliente).
    """
    if accion not in ACCIONES_EVENTO:
        raise ValueError("Accion de auditoria no permitida")

    evento = {
        "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "quien": str(quien)[:128],
        "accion": accion,
        "objetivo": str(objetivo)[:256],
        "resultado": "rechazado" if resultado == "rechazado" else "ok",
    }
    ident = getattr(_contexto, "identidad", None) or {}
    if ident.get("usuario_id"):
        evento["uuid"] = str(ident["usuario_id"])[:64]
    if ident.get("correo"):
        evento["correo"] = str(ident["correo"])[:128]
    if motivo:
        evento["motivo"] = str(motivo)[:512]

    linea = json.dumps(evento, ensure_ascii=False, separators=(",", ":"))
    with _eventos_lock:
        with open(EVENTOS_RUTA, "a", encoding="utf-8") as fichero:
            fichero.write(linea + "\n")


def auditar(quien, accion, objetivo, motivo=None, resultado="ok"):
    """
    registrar_evento pero a prueba de fallos.

    Una peticion no puede fallar porque la auditoria no pueda escribir: si el
    disco esta lleno o falta el directorio, se avisa en el journal y la
    peticion sigue. Al mismo tiempo el error NO se traga en silencio, que es
    justo el problema que este requerimiento viene a resolver.
    """
    try:
        registrar_evento(quien, accion, objetivo, motivo, resultado)
    except Exception as e:
        print("AUDITORIA FALLIDA (%s/%s): %s" % (accion, objetivo, e),
              file=sys.stderr, flush=True)


def _tipo_evento(evento):
    accion = str(evento.get("accion", "")).lower()
    motivo = str(evento.get("motivo", "")).lower()
    if accion == "expulsar" or (accion == "salida" and motivo == "readmitido"):
        return "seguridad"
    if accion in ("acceso", "salida", "observar", "controlar", "congelar"):
        return "sesiones"
    return "sistema"


_BLOQUE_LECTURA = 64 * 1024
TIPOS_ACTIVIDAD = ("todo", "sesiones", "sistema", "seguridad")


def _lineas_inversas(fichero, fin, bloque=None):
    """
    Genera (desplazamiento, bytes) de cada linea del fichero ya abierto, de la
    ultima a la primera, empezando justo antes del byte "fin".

    Lee por bloques desde el final: para pedir los 50 eventos mas recientes de
    un fichero de 100 MB se leen unos 64 KB, no los 100 MB. El desplazamiento
    de la linea es su posicion en bytes, que en un fichero que solo crece al
    final no cambia nunca: por eso sirve de cursor estable (el numero de linea
    cambiaria si se leyera solo la cola).
    """
    bloque = bloque or _BLOQUE_LECTURA
    pos = fin
    resto = b""
    while pos > 0:
        ini = max(0, pos - bloque)
        fichero.seek(ini)
        datos = fichero.read(pos - ini) + resto
        pos = ini
        trozos = datos.split(b"\n")
        if ini > 0:
            # El primer trozo puede ser media linea: se completa con el bloque
            # anterior en la vuelta siguiente.
            resto = trozos[0]
            trozos = trozos[1:]
            base = ini + len(resto) + 1
        else:
            resto = b""
            base = 0
        posiciones = []
        for trozo in trozos:
            posiciones.append(base)
            base += len(trozo) + 1
        for trozo, posicion in zip(reversed(trozos), reversed(posiciones)):
            yield posicion, trozo


def _evento_de_linea(crudo):
    """El evento (dict con ts) de una linea, o None si esta rota o no es uno."""
    if not crudo.strip():
        return None
    try:
        evento = json.loads(crudo.decode("utf-8"))
    except (UnicodeError, ValueError):
        return None
    if not isinstance(evento, dict) or not isinstance(evento.get("ts"), str):
        return None
    return evento


# Total de eventos por tipo. El fichero solo crece al final, asi que el conteo
# es incremental: cada peticion cuenta SOLO los bytes nuevos desde la anterior.
# Sin esto, decir "50 de 312" costaria leer el fichero entero cada vez. Si el
# fichero cambia de inodo o se acorta (logrotate), se vuelve a contar desde 0.
_conteo_actividad = {"ruta": None, "ino": None, "leido": 0,
                     "total": dict.fromkeys(TIPOS_ACTIVIDAD, 0)}
_conteo_actividad_lock = threading.Lock()


def _totales_actividad(fichero):
    """Totales por tipo del fichero abierto, contando solo lo que no se conto."""
    estado = os.fstat(fichero.fileno())
    with _conteo_actividad_lock:
        c = _conteo_actividad
        if (c["ruta"] != EVENTOS_RUTA or c["ino"] != estado.st_ino
                or estado.st_size < c["leido"]):
            c["ruta"], c["ino"], c["leido"] = EVENTOS_RUTA, estado.st_ino, 0
            c["total"] = dict.fromkeys(TIPOS_ACTIVIDAD, 0)
        fichero.seek(c["leido"])
        restante = estado.st_size - c["leido"]
        # Se lee en trozos de lineas, nunca el fichero entero en memoria.
        while restante > 0:
            crudo = fichero.readline()
            if not crudo:
                break
            if not crudo.endswith(b"\n"):
                break   # linea a medio escribir: se cuenta en la proxima
            c["leido"] += len(crudo)
            restante -= len(crudo)
            evento = _evento_de_linea(crudo)
            if evento is None:
                continue
            c["total"]["todo"] += 1
            c["total"][_tipo_evento(evento)] += 1
        return dict(c["total"])


def actividad(desde=None, tipo=None, limite=50):
    """
    Pagina el JSONL de auditoria, del evento mas reciente al mas antiguo.

    Devuelve "eventos", "hay_mas", "siguiente_desde" (cursor para la pagina
    siguiente) y "total": cuantos eventos de ESE tipo hay en el fichero vivo,
    para que la app pueda decir "50 de 312". El total no depende del cursor.

    Cursor: "<ts>|<desplazamiento>". No se toma _eventos_lock: ese cerrojo es
    de las escrituras y leer con el fichero abierto no puede bloquearlas.
    """
    tipo = (tipo or "todo").strip().lower()
    if tipo not in TIPOS_ACTIVIDAD:
        raise ValueError("El tipo debe ser todo, sesiones, sistema o seguridad")
    try:
        limite = int(limite)
    except (TypeError, ValueError):
        raise ValueError("El limite debe ser un numero entre 1 y 100")
    if not 1 <= limite <= 100:
        raise ValueError("El limite debe estar entre 1 y 100")

    cursor = None
    if desde:
        desde = str(desde).strip()
        if "|" in desde:
            marca, ordinal = desde.rsplit("|", 1)
            try:
                cursor = (marca, int(ordinal))
            except ValueError:
                raise ValueError("El cursor desde no es valido")
        else:
            cursor = (desde, -1)

    pagina = []
    hay_mas = False
    total = 0
    sin_total = False
    try:
        with open(EVENTOS_RUTA, "rb") as fichero:
            tamano = os.fstat(fichero.fileno()).st_size
            total = _totales_actividad(fichero)[tipo]
            fin = tamano
            if cursor is not None and cursor[1] >= 0:
                fin = min(tamano, cursor[1])
            for posicion, crudo in _lineas_inversas(fichero, fin):
                evento = _evento_de_linea(crudo)
                if evento is None:
                    continue
                if cursor is not None and (evento["ts"], posicion) >= cursor:
                    continue
                evento = dict(evento)
                evento["tipo"] = _tipo_evento(evento)
                if tipo != "todo" and evento["tipo"] != tipo:
                    continue
                if len(pagina) == limite:
                    hay_mas = True
                    break
                evento["_posicion"] = posicion
                pagina.append(evento)
    except FileNotFoundError:
        # Aun no se ha auditado nada: cero eventos es la verdad.
        pagina, hay_mas, total = [], False, 0
    except OSError:
        # Existe pero no se pudo leer: no se sabe el total, y no se dice cero.
        pagina, hay_mas, sin_total = [], False, True

    siguiente = None
    if hay_mas and pagina:
        ultimo = pagina[-1]
        siguiente = "%s|%d" % (ultimo["ts"], ultimo["_posicion"])
    for evento in pagina:
        evento.pop("_posicion", None)

    respuesta = {"eventos": pagina, "siguiente_desde": siguiente,
                 "hay_mas": hay_mas}
    if not sin_total:
        respuesta["total"] = total
    return respuesta


def limpiar_actor(valor):
    """
    Normaliza un nombre de actor a caracteres inofensivos.

    YA NO se usa con lo que declara el cliente: el parametro "quien" se
    ignora. Se aplica al correo o uuid de la IDENTIDAD AUTENTICADA (ver
    actor_de), por defensa en profundidad contra saltos de linea en un
    fichero que es un JSON por linea.
    """
    bruto = (valor or "").strip()
    limpio = re.sub(r"[^A-Za-z0-9._@-]", "", bruto)[:64]
    return limpio or "app"


def actor_de(identidad):
    """El actor de la auditoria SIEMPRE sale de la identidad autenticada."""
    identidad = identidad or {}
    return limpiar_actor(str(identidad.get("correo") or identidad.get("usuario")
                             or identidad.get("usuario_id") or ""))


def sql(consulta, timeout=12):
    """
    Lanza una consulta contra MariaDB y devuelve las filas ya troceadas.

    La consulta va por STDIN, no incrustada en la linea de comandos.

    No es un capricho: metiendola en el comando hay que anidar tres niveles de
    comillas (Python -> sh -c '...' -> mariadb -e "..."), y una comilla simple
    dentro del SQL cierra el sh -c antes de tiempo. El comando falla, sh()
    devuelve cadena vacia y la API reporta cero sesiones sin dar ningun error:
    justo el tipo de fallo silencioso que no se ve hasta que alguien nota que
    los numeros no cuadran con el panel de Guacamole. Paso por aqui.

    Con stdin el SQL viaja como datos, no como texto que otro shell reinterpreta.
    """
    cmd = ["docker", "exec", "-i", "guacamole_db", "sh", "-c",
           'exec mariadb -uroot -p"$MYSQL_ROOT_PASSWORD" -N -B ' + BASE_GUAC]
    timeout = _tope_lectura(timeout)   # plazo global del estado
    if timeout is None:
        return []
    try:
        r = subprocess.run(cmd, input=consulta, capture_output=True,
                           text=True, timeout=timeout)
        if r.returncode != 0:
            return []
        return [l.split("\t") for l in r.stdout.strip().splitlines() if l.strip()]
    except subprocess.TimeoutExpired:
        if _restante() is not None:
            _anotar_corte()   # lectura colgada dentro de un calculo de estado
        return []
    except Exception:
        return []


def _rol_desde_grupos(valor):
    grupos = {g.strip().lower() for g in str(valor or "").split(",") if g.strip()}
    # El login de Guacamole NO puede producir el rol admin (ARQUITECTURA-
    # SUPABASE.md, seccion 5): el administrador de la app entra solo con un
    # JWT de Supabase. Quien pertenezca a "administradores" recibe maestro.
    if "administradores" in grupos or "maestros" in grupos:
        return "maestro"
    if "alumnos" in grupos:
        return "alumno"
    return None


def autenticar_usuario(usuario, contrasena):
    """Valida una cuenta contra el mismo hash que usa Guacamole JDBC."""
    usuario_valido = isinstance(usuario, str) and nombre_usuario_ok(usuario)
    contrasena_valida = isinstance(contrasena, str) and bool(contrasena)
    filas = []
    if usuario_valido:
        # El nombre ya paso una lista blanca estricta. La contrasena nunca se
        # incorpora al SQL: el hash se calcula dentro de este proceso.
        filas = sql("""
SELECT HEX(u.password_salt), HEX(u.password_hash), u.disabled,
       GROUP_CONCAT(DISTINCT grupo.name ORDER BY grupo.name SEPARATOR ',')
  FROM guacamole_entity e
  JOIN guacamole_user u ON u.entity_id = e.entity_id
  LEFT JOIN guacamole_user_group_member m ON m.member_entity_id = e.entity_id
  LEFT JOIN guacamole_user_group g ON g.user_group_id = m.user_group_id
  LEFT JOIN guacamole_entity grupo ON grupo.entity_id = g.entity_id
 WHERE e.name = '%s' AND e.type = 'USER'
 GROUP BY u.user_id, u.password_salt, u.password_hash, u.disabled;
""" % usuario)

    # Incluso cuando la cuenta no existe se calcula y compara un hash para no
    # convertir la diferencia en una pista barata de enumeracion de usuarios.
    sal_hex = "00" * 32
    hash_hex = "00" * 32
    disabled = "1"
    grupos = ""
    if filas and len(filas[0]) >= 4:
        sal_hex, hash_hex, disabled, grupos = filas[0][:4]

    try:
        candidato = hashlib.sha256(
            ((contrasena if isinstance(contrasena, str) else "")
             + str(sal_hex).upper()).encode("utf-8")
        ).hexdigest().upper()
        coincide = hmac.compare_digest(candidato, str(hash_hex).upper())
    except (UnicodeError, ValueError):
        coincide = False

    rol = _rol_desde_grupos(grupos)
    if (not usuario_valido or not contrasena_valida or not coincide
            or str(disabled) not in ("0", "False", "false") or not rol):
        return None
    return {"usuario": usuario, "rol": rol}


def _purgar_sesiones(ahora):
    for token in [t for t, datos in _sesiones_api.items()
                  if datos["caduca"] <= ahora]:
        del _sesiones_api[token]


def crear_sesion_temporal(identidad, ahora=None):
    ahora = time.time() if ahora is None else ahora
    with _sesiones_api_lock:
        _purgar_sesiones(ahora)
        token = secrets.token_urlsafe(32)
        while token in _sesiones_api:
            token = secrets.token_urlsafe(32)
        _sesiones_api[token] = {
            "usuario": identidad["usuario"],
            "rol": identidad["rol"],
            "caduca": ahora + SESION_VIDA_SEG,
            "revisada": ahora,   # el login acaba de comprobar la cuenta
        }
    return {"token": token, "usuario": identidad["usuario"],
            "rol": identidad["rol"], "vence_en": SESION_VIDA_SEG}


class ErrorIdentidad(Exception):
    """El JWT no dio una identidad. Lleva lo necesario para responder y auditar."""

    def __init__(self, motivo, codigo_http, detalle="",
                 usuario_id=None, correo=None):
        super().__init__("%s: %s" % (motivo, detalle))
        self.motivo = motivo
        self.codigo_http = codigo_http
        self.detalle = detalle
        self.usuario_id = usuario_id   # solo si la FIRMA ya era valida
        self.correo = correo


_auth_mod = None
_auth_lock = threading.Lock()
_cache_sesiones = None


def _modulo_autorizacion():
    """
    Carga autorizacion_supabase.py (junto a este fichero) de forma perezosa.
    Devuelve el modulo, o None si no esta. La importacion de PyJWT ocurre
    dentro de ese modulo y tambien es perezosa: sin bibliotecas la API arranca
    igual y rechaza los JWT (503).
    """
    global _auth_mod
    with _auth_lock:
        if _auth_mod is None:
            try:
                import importlib.util
                ruta = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "autorizacion_supabase.py")
                spec = importlib.util.spec_from_file_location(
                    "autorizacion_supabase", ruta)
                modulo = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(modulo)
                _auth_mod = modulo
            except Exception as e:
                print("AUTORIZACION: no se pudo cargar autorizacion_supabase "
                      "(%s)" % type(e).__name__, file=sys.stderr, flush=True)
                return None
        return _auth_mod


def _cache_lecturas(mod):
    global _cache_sesiones
    with _auth_lock:
        if _cache_sesiones is None:
            _cache_sesiones = mod.CacheSesiones(ttl_seg=JWT_CACHE_TTL_SEG)
        return _cache_sesiones


def _parece_jwt(token):
    return token.count(".") == 2


def identidad_servicio():
    """Identidad del token estatico: servicio con ambito minimo, sin admin."""
    return {"usuario": ACTOR_SERVICIO, "rol": "servicio",
            "permisos": list(PERMISOS_SERVICIO), "origen": "servicio",
            "heredado": True}


def _identidad_jwt(token, ahora=None, vivo=False):
    """
    JWT de Supabase -> identidad. Firma en local y despues sesion en vivo.
    Con vivo=True no se usa cache (acciones sensibles). Lanza ErrorIdentidad;
    ante cualquier duda RECHAZA, jamas permite por no poder comprobar.
    """
    if not SUPABASE_URL or not SUPABASE_CLAVE_PUBLICABLE:
        raise ErrorIdentidad("sin_configuracion", 503,
                             "la autenticacion por JWT no esta configurada")
    mod = _modulo_autorizacion()
    if mod is None:
        raise ErrorIdentidad("sin_biblioteca", 503,
                             "falta el modulo de autorizacion")
    try:
        claims = mod.verificar_firma(
            token, url_supabase=SUPABASE_URL, emisor=SUPABASE_EMISOR or None,
            audiencia=SUPABASE_AUDIENCIA, ahora=ahora)
    except mod.ErrorAutorizacion as e:
        raise ErrorIdentidad(e.motivo, e.codigo_http, e.detalle)
    except Exception:
        raise ErrorIdentidad("error_interno", 503, "no se pudo verificar el token")

    sub = claims.get("sub")
    correo_claim = claims.get("email") if isinstance(claims.get("email"), str) else None
    try:
        sesion = mod.autorizar(
            token, None, url_supabase=SUPABASE_URL,
            clave_publicable=SUPABASE_CLAVE_PUBLICABLE, verificar_local=False,
            cache=None if vivo else _cache_lecturas(mod), ahora=ahora)
    except mod.ErrorAutorizacion as e:
        raise ErrorIdentidad(e.motivo, e.codigo_http, e.detalle,
                             usuario_id=sub, correo=correo_claim)
    except Exception:
        raise ErrorIdentidad("error_interno", 503, "no se pudo comprobar la sesion",
                             usuario_id=sub, correo=correo_claim)

    uid = sesion.get("usuario_id") or sub
    correo = sesion.get("correo") or correo_claim
    roles = list(sesion.get("roles") or [])
    return {"usuario": correo or uid, "usuario_id": uid, "correo": correo,
            "rol": "admin" if "admin" in roles else "usuario", "roles": roles,
            "permisos": list(sesion.get("permisos") or []),
            "origen": "jwt", "heredado": False}


def estado_cuenta_guacamole(usuario):
    """
    "habilitada", "deshabilitada" o "desconocida" (no se pudo leer la base).

    Una cuenta que ya no existe cuenta como deshabilitada. La consulta agrega
    para devolver SIEMPRE una fila: asi una lista vacia solo puede ser un fallo
    de la base, y ese caso se distingue del de una cuenta borrada.
    """
    if not isinstance(usuario, str) or not nombre_usuario_ok(usuario):
        return "deshabilitada"
    filas = sql(
        "SELECT IFNULL(MAX(u.disabled), 'ausente') FROM guacamole_entity e "
        "JOIN guacamole_user u ON u.entity_id = e.entity_id "
        "WHERE e.name = '%s' AND e.type = 'USER';" % usuario)
    if not filas or not filas[0]:
        return "desconocida"
    return "habilitada" if str(filas[0][0]) in ("0", "False", "false") else "deshabilitada"


def _revalidar_sesion(token, usuario, ahora):
    """Mira la cuenta en Guacamole. Si esta deshabilitada, mata el token (403);
    si no se puede comprobar, rechaza (503) sin matarlo: ante la duda no se
    permite, pero un tropiezo de la base no cierra la sesion de nadie."""
    estado = estado_cuenta_guacamole(usuario)
    if estado == "habilitada":
        with _sesiones_api_lock:
            if token in _sesiones_api:
                _sesiones_api[token]["revisada"] = ahora
        return
    if estado == "deshabilitada":
        with _sesiones_api_lock:
            _sesiones_api.pop(token, None)
        raise ErrorIdentidad("cuenta_deshabilitada", 403,
                             "Tu cuenta esta deshabilitada. Vuelve a iniciar sesion.")
    raise ErrorIdentidad("sin_comprobar", 503,
                         "no se pudo comprobar que tu cuenta siga habilitada")


def identidad_token(token, ahora=None, vivo=False):
    """
    Punto unico de autenticacion. Devuelve la identidad del bearer o None.

    La identidad lleva: usuario, rol, permisos y origen (jwt | sesion |
    servicio). Un JWT que no se puede aceptar lanza ErrorIdentidad (con el
    codigo HTTP que corresponde: 401, 403 o 503) en lugar de devolver None.
    """
    if not isinstance(token, str) or not token:
        return None
    if TOKEN and hmac.compare_digest(token.encode("utf-8"), TOKEN.encode("utf-8")):
        return identidad_servicio()
    if _parece_jwt(token):
        return _identidad_jwt(token, ahora, vivo)

    ahora = time.time() if ahora is None else ahora
    hallada = None
    with _sesiones_api_lock:
        _purgar_sesiones(ahora)
        for esperado, datos in _sesiones_api.items():
            if hmac.compare_digest(token, esperado):
                hallada = (esperado, dict(datos))
                break
    if hallada is None:
        return None
    clave, datos = hallada
    # La consulta va fuera del cerrojo: tarda un docker exec.
    if vivo or ahora - datos.get("revisada", 0) >= SESION_REVALIDAR_SEG:
        _revalidar_sesion(clave, datos["usuario"], ahora)
    return {"usuario": datos["usuario"], "rol": datos["rol"],
            "permisos": [], "origen": "sesion", "heredado": False}


# Quien puede decirnos la IP real del cliente. La red "frontal" de Docker no
# tiene subred fija en el compose, asi que se acota a loopback y al rango por
# defecto de los puentes de Docker (172.16.0.0/12), no a todo lo privado: 10.x
# y 192.168.x (la VPC) no cuentan. Si el compose fija una subred, se declara
# aqui con AR_PROXY_CONFIABLE (CIDR separados por comas) y sustituye al rango.
def _redes_proxy_confiables():
    bruto = os.environ.get("AR_PROXY_CONFIABLE", "").strip()
    redes = []
    for trozo in (bruto.split(",") if bruto else ["172.16.0.0/12"]):
        try:
            redes.append(ipaddress.ip_network(trozo.strip(), strict=False))
        except ValueError:
            continue
    return redes or [ipaddress.ip_network("172.16.0.0/12")]


REDES_PROXY_CONFIABLES = _redes_proxy_confiables()


def _peer_confiable(peer):
    if peer.is_loopback:
        return True
    return any(peer.version == red.version and peer in red
               for red in REDES_PROXY_CONFIABLES)


def _clave_login(ip, usuario):
    return (ip, str(usuario or "").lower())


def _podar_fallos(clave, ahora):
    intentos = _intentos_login.get(clave)
    if intentos is None:
        return deque()
    limite = ahora - LOGIN_VENTANA_SEG
    while intentos and intentos[0] <= limite:
        intentos.popleft()
    if not intentos:
        _intentos_login.pop(clave, None)
        return deque()
    return intentos


def _acotar_intentos(ahora):
    """Mantiene el diccionario bajo LOGIN_MAX_CLAVES (llamar con el cerrojo)."""
    if len(_intentos_login) < LOGIN_MAX_CLAVES:
        return
    for clave in list(_intentos_login):
        _podar_fallos(clave, ahora)
    while len(_intentos_login) >= LOGIN_MAX_CLAVES:
        mas_viejo = min(_intentos_login, key=lambda k: _intentos_login[k][-1])
        del _intentos_login[mas_viejo]


def login_bloqueado(ip, usuario="", ahora=None):
    ahora = time.time() if ahora is None else ahora
    with _intentos_login_lock:
        intentos = _podar_fallos(_clave_login(ip, usuario), ahora)
        return len(intentos) >= LOGIN_MAX_FALLOS


def registrar_fallo_login(ip, usuario="", ahora=None):
    ahora = time.time() if ahora is None else ahora
    clave = _clave_login(ip, usuario)
    with _intentos_login_lock:
        intentos = _podar_fallos(clave, ahora)
        if not intentos:
            _acotar_intentos(ahora)
            intentos = _intentos_login.setdefault(clave, deque())
        intentos.append(ahora)
        return len(intentos) >= LOGIN_MAX_FALLOS


def limpiar_fallos_login(ip, usuario=""):
    with _intentos_login_lock:
        _intentos_login.pop(_clave_login(ip, usuario), None)


# Mapa de ruta a permiso (ARQUITECTURA-SUPABASE.md, seccion 7). /salud es
# publica y no esta aqui. Los POST son las acciones sensibles: se autorizan
# SIEMPRE en vivo, sin cache.
PERMISO_RUTA = {
    ("GET", "/"): "infraestructura.consultar",
    ("GET", "/api/v1/estado"): "infraestructura.consultar",
    ("GET", "/api/v1/recursos"): "infraestructura.consultar",
    ("GET", "/api/v1/servicios"): "infraestructura.consultar",
    ("GET", "/api/v1/sesiones"): "infraestructura.consultar",
    ("GET", "/api/v1/alertas"): "infraestructura.consultar",
    ("GET", "/api/v1/avisos"): "infraestructura.consultar",
    ("GET", "/api/v1/actividad"): "auditoria.consultar",
    ("GET", "/api/v1/escritorio"): "escritorios.observar",
    # Solo para el token de servicio del despliegue: comprueba que la API llega
    # a Guacamole sin entregar ninguna URL ni dejar un "acceso" en la auditoria.
    ("GET", "/api/v1/comprobar-escritorio"): "despliegue.comprobar",
    ("POST", "/api/v1/expulsar"): "sesiones.expulsar",
    ("POST", "/api/v1/readmitir"): "sesiones.readmitir",
    ("POST", "/api/v1/congelar"): "sesiones.congelar",
    ("POST", "/api/v1/descongelar"): "sesiones.descongelar",
    ("POST", "/api/v1/avisos/reconocer"): "avisos.reconocer",
}
# Rutas que revalidan la cuenta EN VIVO en cada peticion (sin esperar a
# SESION_REVALIDAR_SEG). Lista EXPLICITA: deducirla del metodo dejaba fuera
# GET /escritorio, que entrega una URL de acceso a un escritorio (API-01: un
# alumno expulsado seguia recibiendola hasta 60 s despues).
#  - Todos los POST: son acciones.
#  - GET /escritorio: entrega una capacidad (la URL) que sobrevive a la
#    expulsion; no admite ventana.
#  - GET /actividad NO entra: solo lee registros pasados, no concede nada que
#    siga valiendo, asi que una ventana de 60 s equivale a la de cualquier
#    otra lectura. Revalidarla cuesta una consulta a Supabase por peticion.
#  - GET /estado NO entra: la app lo pide cada pocos segundos y revalidarlo en
#    vivo devolveria el problema de coste que ya se cerro.
RUTAS_SENSIBLES = frozenset({
    ("GET", "/api/v1/escritorio"),
    ("POST", "/api/v1/expulsar"),
    ("POST", "/api/v1/readmitir"),
    ("POST", "/api/v1/congelar"),
    ("POST", "/api/v1/descongelar"),
    ("POST", "/api/v1/avisos/reconocer"),
})
# Rutas cuyo rechazo (de una identidad de Supabase) se deja en la auditoria,
# con la accion con la que se registraria si hubiera salido bien.
ACCION_RECHAZO = {
    ("GET", "/api/v1/escritorio"): "observar",
    ("POST", "/api/v1/expulsar"): "expulsar",
    ("POST", "/api/v1/readmitir"): "salida",
    ("POST", "/api/v1/congelar"): "congelar",
    ("POST", "/api/v1/descongelar"): "congelar",
    ("POST", "/api/v1/avisos/reconocer"): "reconocer",
}


# Lo que puede hacer una sesion de Guacamole (origen "sesion"), por rol. Es una
# lista explicita y se niega todo lo que no aparece: antes el final de
# tiene_permiso era un comodin para maestro, y cualquier ruta nueva en
# PERMISO_RUTA se le abria sola. La capacidad de hoy se conserva tal cual;
# lo que se cierra es el automatismo. Una ruta nueva exige escribirla aqui.
_PERMISOS_LECTURA = ("infraestructura.consultar", "escritorios.observar")
_PERMISOS_MAESTRO = _PERMISOS_LECTURA + (
    "sesiones.expulsar", "sesiones.readmitir", "sesiones.congelar",
    "sesiones.descongelar", "avisos.reconocer", "auditoria.consultar",
)
PERMISOS_SESION = {
    "alumno": frozenset(_PERMISOS_LECTURA),
    "maestro": frozenset(_PERMISOS_MAESTRO),
    "admin": frozenset(_PERMISOS_MAESTRO),
}


def tiene_permiso(identidad, permiso):
    """
    Autorizacion por permiso. JWT y servicio: el permiso tiene que estar en su
    lista. Sesion de Guacamole (no tiene permisos de Supabase): decide la tabla
    PERMISOS_SESION por rol y niega por defecto.
    """
    if not identidad:
        return False
    if permiso is None:
        return True
    origen = identidad.get("origen", "sesion")
    if origen in ("jwt", "servicio"):
        return permiso in (identidad.get("permisos") or ())
    # El escritorio concreto se acota aparte (puede_abrir_escritorio).
    return permiso in PERMISOS_SESION.get(identidad.get("rol"), ())


def puede_controlar(identidad):
    """Chequeo por rol de las sesiones de Guacamole (maestro). JWT y servicio
    se autorizan por permiso con tiene_permiso, nunca por este atajo."""
    return (bool(identidad) and identidad.get("origen", "sesion") == "sesion"
            and identidad.get("rol") in ("admin", "maestro"))


def puede_abrir_escritorio(identidad, conexion):
    if not identidad:
        return False
    if identidad.get("origen", "sesion") in ("jwt", "servicio"):
        return tiene_permiso(identidad, "escritorios.observar")
    if identidad.get("rol") in ("admin", "maestro"):
        return True
    return (identidad.get("rol") == "alumno"
            and CONEXIONES_USUARIO.get(conexion) == identidad.get("usuario"))


def puerto_escucha(puerto, host="127.0.0.1"):
    """True/False, o None si el plazo global del estado ya no deja probarlo
    (no se sabe: quien llama no debe tomarlo por "cerrado")."""
    tope = _tope_lectura(0.5)
    if tope is None:
        return None
    with socket.socket() as s:
        s.settimeout(tope)
        return s.connect_ex((host, puerto)) == 0


# ---------------------------------------------------------------- metricas

_cpu_previo = {"total": 0, "ocioso": 0}


def cpu_por_ciento():
    """
    Uso de CPU a partir de /proc/stat.

    Se calcula como delta entre llamadas, que es la unica forma correcta:
    /proc/stat da contadores acumulados desde el arranque, no un porcentaje.
    La primera llamada tras iniciar el servicio devuelve el promedio desde
    el arranque; a partir de la segunda, el uso real del intervalo.

    Devuelve None si no se pudo leer o no pasaron ticks entre las dos lecturas:
    un 0.0 inventado diria "el servidor esta en reposo" justo cuando no se sabe.
    """
    try:
        with open("/proc/stat") as f:
            campos = [int(x) for x in f.readline().split()[1:]]
    except Exception:
        return None

    total = sum(campos)
    ocioso = campos[3] + (campos[4] if len(campos) > 4 else 0)  # idle + iowait

    dt = total - _cpu_previo["total"]
    di = ocioso - _cpu_previo["ocioso"]
    _cpu_previo["total"], _cpu_previo["ocioso"] = total, ocioso

    if dt <= 0:
        return None
    return round(100.0 * (dt - di) / dt, 1)


def memoria():
    datos = {}
    try:
        with open("/proc/meminfo") as f:
            for linea in f:
                k, _, v = linea.partition(":")
                datos[k] = int(v.split()[0])  # kB
    except Exception:
        return {}

    total = datos.get("MemTotal", 0)
    disp = datos.get("MemAvailable", 0)
    usada = total - disp
    swap_total = datos.get("SwapTotal", 0)
    swap_libre = datos.get("SwapFree", 0)

    return {
        "total_mb": round(total / 1024),
        "usada_mb": round(usada / 1024),
        "disponible_mb": round(disp / 1024),
        "por_ciento": round(100.0 * usada / total, 1) if total else 0.0,
        "swap_total_mb": round(swap_total / 1024),
        "swap_usada_mb": round((swap_total - swap_libre) / 1024),
    }


def disco():
    try:
        u = shutil.disk_usage("/")
        return {"total_gb": round(u.total / 1024**3, 1),
                "usado_gb": round(u.used / 1024**3, 1),
                "por_ciento": round(100.0 * u.used / u.total, 1)}
    except Exception:
        return {}


def red():
    """Trafico acumulado de todas las interfaces salvo loopback."""
    rx = tx = 0
    try:
        with open("/proc/net/dev") as f:
            for linea in f.readlines()[2:]:
                nombre, _, resto = linea.partition(":")
                if nombre.strip() == "lo":
                    continue
                c = resto.split()
                rx += int(c[0])
                tx += int(c[8])
    except Exception:
        return {}   # ilegible: ausente, no 0 MB
    return {"entrada_mb": round(rx / 1024**2, 1), "salida_mb": round(tx / 1024**2, 1)}


def arranque():
    try:
        with open("/proc/uptime") as f:
            seg = float(f.readline().split()[0])
        return {"segundos": int(seg), "texto": formato_duracion(seg)}
    except Exception:
        return {}   # ilegible: ausente, no "encendido desde hace 0 min"


def desde_hace(fecha):
    """
    Convierte "2026-08-12 23:04:34" en "hace 12 min".

    MariaDB guarda las fechas del historial en UTC, igual que el reloj de la
    instancia, asi que se comparan en UTC y no hay que adivinar zona horaria.
    """
    if not fecha or fecha in ("NULL", ""):
        return None
    try:
        t = time.mktime(time.strptime(fecha, "%Y-%m-%d %H:%M:%S"))
        # strptime interpreta en local; el reloj de la instancia esta en UTC,
        # asi que se compara contra la misma referencia.
        delta = time.mktime(time.gmtime()) - t
        if delta < 0:
            delta = 0
        return "hace " + formato_duracion(delta) if delta >= 60 else "hace un momento"
    except Exception:
        return None


def formato_duracion(seg):
    seg = int(seg)
    d, seg = divmod(seg, 86400)
    h, seg = divmod(seg, 3600)
    m = seg // 60
    if d:
        return "%d d %02d h" % (d, h)
    if h:
        return "%d h %02d min" % (h, m)
    return "%d min" % m


# ---------------------------------------------------------------- servicios

CONTENEDORES = [
    ("Entrada web", PROXY_CONTENEDOR, "Recibe las visitas de internet y pone el candado de seguridad.", "443"),
    ("Portal", "guacamole_web", "La pagina donde el alumno entra y ve su escritorio.", "8080"),
    ("Traductor", "guacd", "Convierte la pantalla del servidor para que se vea en el navegador.", "4822"),
    ("Base de datos", "guacamole_db", "Guarda los usuarios, sus permisos y el registro de conexiones.", "3306"),
]


def estados_contenedores(nombres):
    """
    Estado de varios contenedores con UN solo "docker inspect".

    Antes era un proceso por contenedor (cuatro por peticion). Devuelve un dict
    nombre -> (tono, texto, desde). Lo que Docker no contesta NO se inventa:
    si el comando falla o se cuelga, o si el demonio no responde, el contenedor
    queda en "warn / Sin datos" y no en "No existe". Solo se dice "No existe"
    cuando Docker mismo contesta que no hay tal objeto.

    OJO con la plantilla: .State.Health solo existe si la imagen declara un
    HEALTHCHECK. Referenciarla directamente hace que "docker inspect" falle
    entero en los contenedores que no lo tienen, y el servicio se reporta
    como "No existe" aunque este corriendo perfectamente. De los cuatro
    contenedores solo guacd trae healthcheck, asi que sin el "{{if}}" los
    otros tres salian caidos siempre.
    """
    plantilla = ("{{.Name}}|{{.State.Status}}|"
                 "{{if .State.Health}}{{.State.Health.Status}}{{end}}|"
                 "{{.State.StartedAt}}")
    salida = _correr(["docker", "inspect", "-f", plantilla] + list(nombres))
    sin_datos = ("warn", "Sin datos", "")
    if salida is None:
        return {n: sin_datos for n in nombres}
    codigo, texto, error = salida

    encontrados = {}
    for linea in texto.splitlines():
        partes = linea.strip().split("|")
        if len(partes) >= 4:
            encontrados[partes[0].lstrip("/")] = partes[1:4]

    resultado = {}
    for nombre in nombres:
        if nombre not in encontrados:
            # Docker dijo "No such object" para este nombre: ese si es un
            # "no existe" de verdad. Cualquier otro motivo es "no se pudo leer".
            inexistente = codigo != 0 and "no such" in (error or "").lower()
            resultado[nombre] = (("crit", "No existe", "") if inexistente
                                 else sin_datos)
            continue
        estado, salud, desde = encontrados[nombre]
        if estado != "running":
            resultado[nombre] = ("crit", "Detenido", desde)
        elif salud == "starting":
            # Transitorio: arranco pero aun no pasa su propio healthcheck.
            resultado[nombre] = ("warn", "Arrancando", desde)
        elif salud == "unhealthy":
            resultado[nombre] = ("warn", "Con problemas", desde)
        else:
            resultado[nombre] = ("ok", "Operativo", desde)
    return resultado


def servicios():
    direccion_servidor = obtener_ip_privada()
    encendido = arranque().get("texto")
    lista = [{
        "nombre": "Servidor",
        "clave": "ec2",
        "descripcion": "La maquina en la nube donde vive todo el laboratorio.",
        "estado": "ok",
        "estado_texto": "Operativo",
        # direccion es el nombre correcto. puerto se conserva durante esta
        # version para no romper clientes anteriores.
        "direccion": direccion_servidor,
        "puerto": direccion_servidor,
        "uptime": encendido or "",
        "evento": ("Encendido desde hace %s." % encendido if encendido
                   else "No se pudo leer cuanto lleva encendido."),
    }]

    contenedores = estados_contenedores([c[1] for c in CONTENEDORES])
    for etiqueta, contenedor, desc, puerto in CONTENEDORES:
        estado, texto, desde = contenedores[contenedor]
        lista.append({
            "nombre": etiqueta,
            "clave": contenedor,
            "descripcion": desc,
            "estado": estado,
            "estado_texto": texto,
            "puerto": puerto,
            "uptime": desde[:19].replace("T", " ") if desde else "",
            "evento": "Contenedor %s: %s." % (contenedor, texto.lower()),
        })

    # Escritorios: una unit de systemd por usuario
    unidades = _correr(["systemctl", "list-units", "vncserver-*.service",
                        "--no-legend", "--plain"])
    leido = unidades is not None and unidades[0] == 0
    lineas_unidades = unidades[1].splitlines() if leido else []
    total_unidades = len([l for l in lineas_unidades if l.strip()])
    sondeos = [(p, puerto_escucha(p, direccion_servidor or "127.0.0.1"))
               for p in range(5901, 5910)]
    puertos = [p for p, abierto in sondeos if abierto]
    sin_sondear = any(abierto is None for _, abierto in sondeos)

    if not leido or sin_sondear:
        # systemd no contesto (o el plazo se acabo a media prueba de puertos):
        # no se sabe cuantos escritorios hay, y "Sin configurar" o "Detenido"
        # serian afirmaciones falsas.
        est, txt = "warn", "Sin datos"
    elif total_unidades == 0:
        est, txt = "crit", "Sin configurar"
    elif len(puertos) == 0:
        est, txt = "crit", "Detenido"
    elif len(puertos) < total_unidades:
        est, txt = "warn", "Revisando"
    else:
        est, txt = "ok", "Operativo"

    lista.append({
        "nombre": "Escritorios",
        "clave": "vnc",
        "descripcion": "Los escritorios Linux, uno por persona.",
        "estado": est,
        "estado_texto": txt,
        "puerto": "-".join([str(puertos[0]), str(puertos[-1])]) if puertos else "ninguno",
        "uptime": "",
        "evento": ("%d de %d escritorios escuchando."
                   % (len(puertos), max(total_unidades, len(puertos)))
                   if leido and not sin_sondear
                   else "No se pudo leer la lista de escritorios."),
    })
    return lista


_ip_privada = None


def obtener_ip_privada():
    """
    IP privada de la instancia dentro de la VPC.

    Se obtiene abriendo un socket UDP hacia una direccion externa y leyendo la
    IP local que el kernel elige para esa ruta. No envia ni un solo paquete
    (UDP no establece conexion) y no depende de "hostname -I", que bajo
    systemd con ProtectSystem no siempre resuelve igual y devolvia 127.0.0.1.
    """
    global _ip_privada
    if _ip_privada is None:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.settimeout(1.0)
                s.connect(("10.255.255.255", 1))
                _ip_privada = s.getsockname()[0]
        except Exception:
            _ip_privada = sh("hostname -I | cut -d' ' -f1") or "127.0.0.1"
    return _ip_privada


# ---------------------------------------------------------------- sesiones

# Un renglon "marca" abre la consulta de cuentas bloqueadas. Sin ella, una
# consulta que FALLA (sql() devuelve []) y una que no encuentra a nadie
# bloqueado serian indistinguibles, y un fallo se leeria como "nadie bloqueado".
_SQL_BLOQUEADAS = (
    "SELECT 0, '' UNION ALL "
    "SELECT 1, e.name FROM guacamole_user u "
    "JOIN guacamole_entity e ON e.entity_id = u.entity_id "
    "WHERE e.type = 'USER' AND u.disabled = 1;")


def cuentas_bloqueadas():
    """
    Conjunto de nombres de usuario con la cuenta deshabilitada, en UNA consulta
    (no una por conexion), o None si no se pudo leer.

    "Deshabilitada" es lo que deja expulsar() en guacamole_user.disabled.
    """
    filas = sql(_SQL_BLOQUEADAS, timeout=TIMEOUT_LECTURA_SEG)
    if not filas:
        return None
    nombres = set()
    for f in filas:
        # Solo cuentan las filas "1<TAB>nombre". La marca "0<TAB>" llega a veces
        # como ['0'] (sql() hace strip() de la salida y se come el tabulador
        # final): se ignora, no es un nombre.
        if len(f) >= 2 and f[0] == "1" and f[1]:
            nombres.add(f[1])
    return nombres


def estados_congelacion(propietarios):
    """
    FreezerState de varios escritorios con UN solo "systemctl show" (antes, uno
    por conexion). Devuelve {usuario: True/False} SOLO para los que pudo leer:
    el que no aparece es porque no se sabe, y quien llama lo deja ausente.
    Devuelve None si la lectura entera fallo (como cuentas_bloqueadas): {}
    significa "nadie a quien preguntar", None significa "no se pudo leer".
    """
    nombres = sorted({u for u in propietarios if nombre_usuario_ok(u)})
    if not nombres:
        return {}
    unidades = {"vncserver-%s.service" % u: u for u in nombres}
    salida = _correr(["systemctl", "show", "-p", "Id", "-p", "FreezerState"]
                     + list(unidades))
    if salida is None or salida[0] != 0:
        return None
    resultado = {}
    for bloque in salida[1].split("\n\n"):
        datos = dict(l.split("=", 1) for l in bloque.splitlines() if "=" in l)
        usuario = unidades.get(datos.get("Id", ""))
        if usuario and datos.get("FreezerState"):
            resultado[usuario] = datos["FreezerState"].strip() == "frozen"
    return resultado


def _estado_conexion(congelado, activa, bloqueada, escuchando):
    """
    (texto, tono) de una conexion. El orden es el de lo que mas importa ver:
    Congelado, En uso, Retirado, Libre, Escritorio caido. "Retirado" va detras de
    "En uso" porque un alumno retirado no deberia tener sesion; si la base dijera
    lo contrario, gana lo que se ve (hay alguien dentro).
    """
    if congelado:
        return "Congelado", "warn"
    if activa:
        return "En uso", "live"
    if bloqueada:
        return "Retirado", "warn"
    if bloqueada is None:
        # No se pudo leer si la cuenta esta bloqueada, y sin eso no se puede
        # distinguir "Libre" de "Retirado". Decir "Libre" seria inventarse el
        # dato que falta, justo lo que el requerimiento prohibe: un alumno
        # retirado se veria disponible y el boton de Readmitir no apareceria.
        return "Sin datos", "desconocido"
    if congelado is None:
        # Igual que bloqueada: no se pudo leer FreezerState. Va DESPUES de
        # Congelado/En uso/Retirado (lo que SI se sabe o se ve gana) y ANTES de
        # Libre / Escritorio caido: un escritorio congelado no responde en su
        # puerto y se veria "caido" o, peor, "Libre" sin boton de Descongelar.
        return "Sin datos", "desconocido"
    if escuchando is None:
        # El plazo del estado se acabo antes de probar el puerto.
        return "Sin datos", "desconocido"
    if escuchando:
        return "Libre", "mute"
    return "Escritorio caido", "crit"


def sesiones():
    """
    Conexiones definidas en Guacamole y cuales estan en uso.

    La actividad sale de guacamole_connection_history: una fila con end_date
    NULL es una sesion abierta ahora mismo. Es la misma fuente que usa el
    panel de Guacamole, asi que los numeros coinciden con lo que ve el
    administrador en la web.

    Cuesta tres procesos como mucho, vengan las conexiones que vengan: la
    consulta de conexiones, la de cuentas bloqueadas y un systemctl para todos
    los escritorios. Un dato que no se pudo leer (congelado, bloqueada) se
    OMITE de la conexion: no se rellena con false.

    "ultima_sesion" es la fecha de fin mas reciente del historial. El historial
    deja filas fantasma con end_date nulo (ver sesiones_activas_de), asi que
    puede quedarse corta respecto al uso real; sin historial va a null.
    """
    consulta = """
SELECT c.connection_name,
       MAX(CASE WHEN p.parameter_name = 'port' THEN p.parameter_value END),
       c.connection_id,
       (SELECT COUNT(*) FROM guacamole_connection_history h
         WHERE h.connection_id = c.connection_id AND h.end_date IS NULL),
       (SELECT MIN(h2.start_date) FROM guacamole_connection_history h2
         WHERE h2.connection_id = c.connection_id AND h2.end_date IS NULL),
       (SELECT GROUP_CONCAT(DISTINCT h3.username) FROM guacamole_connection_history h3
         WHERE h3.connection_id = c.connection_id AND h3.end_date IS NULL),
       (SELECT MAX(h4.end_date) FROM guacamole_connection_history h4
         WHERE h4.connection_id = c.connection_id AND h4.end_date IS NOT NULL)
FROM guacamole_connection c
LEFT JOIN guacamole_connection_parameter p ON p.connection_id = c.connection_id
GROUP BY c.connection_id
ORDER BY c.connection_name;
"""
    cortes_antes = _cortes()
    filas = sql(consulta, timeout=TIMEOUT_LECTURA_SEG)
    if _cortes() > cortes_antes:
        # El plazo global se acabo ANTES de poder leer las conexiones: no se
        # sabe cuantas hay ni cuantas estan en uso. Ni "activas" ni
        # "conexiones" se rellenan: un 0 o una lista vacia serian inventados.
        return {"limite": LIMITE_SESIONES}
    bloqueados = cuentas_bloqueadas() if filas else None
    congelados = estados_congelacion(
        [CONEXIONES_USUARIO.get(f[0]) for f in filas if f and CONEXIONES_USUARIO.get(f[0])])

    items = []
    for campos in filas:
        if len(campos) < 4:
            continue
        nombre, puerto, cid, abiertas = campos[0], campos[1], campos[2], campos[3]
        desde = campos[4] if len(campos) > 4 else "NULL"
        quien = campos[5] if len(campos) > 5 else "NULL"
        ultima = campos[6] if len(campos) > 6 else "NULL"
        activa = abiertas not in ("0", "NULL", "")
        escuchando = puerto_escucha(int(puerto), obtener_ip_privada()) if puerto.isdigit() else False
        # None = el plazo no dejo probarlo: "escritorio_listo" va ausente.
        propietario = CONEXIONES_USUARIO.get(nombre)

        # Sin propietario no hay cuenta que bloquear ni unidad que congelar:
        # ahi "false" es la verdad. Con propietario, solo si se pudo leer.
        if not propietario:
            congelado = False
        elif congelados is None:
            congelado = None   # systemctl no contesto: no se sabe
        else:
            congelado = congelados.get(propietario)
        if bloqueados is None:
            bloqueada = None
        else:
            bloqueada = bool(propietario) and propietario in bloqueados

        # congelado y bloqueada se pasan TAL CUAL, sin bool(): None significa
        # "no se pudo leer", y _estado_conexion lo distingue de False.
        texto, tono = _estado_conexion(congelado, activa, bloqueada,
                                       escuchando)
        item = {
            "conexion": nombre,
            "id": cid,
            "puerto": puerto,
            "activa": activa,
            "usuario": None if quien in ("NULL", "") else quien,
            "propietario": propietario,
            "desde": None if desde in ("NULL", "") else desde,
            "desde_texto": desde_hace(desde),
            "ultima_sesion": None if ultima in ("NULL", "") else ultima,
            "ultima_sesion_texto": desde_hace(ultima),
            "estado_texto": texto,
            "estado": tono,
        }
        if escuchando is not None:
            item["escritorio_listo"] = escuchando
        if congelado is not None:
            item["congelado"] = congelado
        if bloqueada is not None:
            item["bloqueada"] = bloqueada
        items.append(item)

    return {"limite": LIMITE_SESIONES,
            "activas": sum(1 for i in items if i["activa"]),
            "conexiones": items}


# ------------------------------------------------------- escritorio remoto

# La sesion de Guacamole se reutiliza mientras siga viva. Pedir una nueva en
# cada toque llenaria guacamole_user_history de entradas de "supervisor" y
# ensuciaria la auditoria de quien entro a que.
_guac = {"token": None, "fuente": None, "caduca": 0}
_guac_lock = threading.Lock()

# Guacamole invalida el token tras una hora de inactividad. Se renueva a los 45
# minutos para no llegar nunca al borde con una sesion abierta a medias.
GUAC_VIDA_SEG = 45 * 60


def _guac_pedir_token():
    """
    Autentica contra la API REST de Guacamole y devuelve (token, fuente_datos).

    "fuente_datos" es el identificador del backend de autenticacion (aqui
    "mysql"). Hace falta para construir el identificador de cliente: Guacamole
    admite varios backends a la vez y el id de conexion solo es unico dentro
    de uno.
    """
    datos = urllib.parse.urlencode({
        "username": GUAC_USUARIO,
        "password": GUAC_PASSWORD,
    }).encode("utf-8")

    peticion = urllib.request.Request(
        GUAC_INTERNA.rstrip("/") + "/api/tokens",
        data=datos,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    with urllib.request.urlopen(peticion, timeout=10) as r:
        cuerpo = json.loads(r.read().decode("utf-8"))
    return cuerpo["authToken"], cuerpo.get("dataSource", "mysql")


def guac_sesion():
    """Token de Guacamole vigente, pidiendo uno nuevo solo si hace falta."""
    with _guac_lock:
        if _guac["token"] and time.time() < _guac["caduca"]:
            return _guac["token"], _guac["fuente"]
        token, fuente = _guac_pedir_token()
        _guac.update({"token": token, "fuente": fuente,
                      "caduca": time.time() + GUAC_VIDA_SEG})
        return token, fuente


def guac_invalidar():
    with _guac_lock:
        _guac.update({"token": None, "fuente": None, "caduca": 0})


def identificador_cliente(id_conexion, fuente):
    """
    Identificador que Guacamole espera en /#/client/<esto>.

    Es base64 de tres campos separados por bytes nulos: id de la conexion, el
    tipo ("c" de connection, frente a "g" de grupo) y la fuente de datos.
    Se documenta aqui porque no hay forma de deducirlo leyendo la URL: en el
    navegador solo se ve la cadena ya codificada.
    """
    crudo = ("%s\0c\0%s" % (id_conexion, fuente)).encode("utf-8")
    return base64.b64encode(crudo).decode("ascii")


def _preparar_escritorio(nombre_conexion):
    """
    Lo comun a abrir y a comprobar un escritorio: encuentra la conexion en
    Guacamole y consigue la sesion de supervisor. Devuelve
    ((id_conexion, token, fuente), None) o (None, (error, detalle)).
    """
    if not GUAC_PASSWORD:
        return None, ("Guacamole no esta configurado en la API",
                      "Falta AR_GUAC_PASSWORD. Relanza el rol api de Ansible.")

    filas = sql("SELECT connection_id FROM guacamole_connection "
                "WHERE connection_name = '%s';" % nombre_conexion.replace("'", ""))
    if not filas:
        return None, ("Esa conexion no existe en Guacamole",
                      "Revisa el nombre en la pestana Sesiones.")
    id_conexion = filas[0][0]

    try:
        token, fuente = guac_sesion()
    except urllib.error.HTTPError as e:
        guac_invalidar()
        if e.code == 403:
            return None, ("Guacamole rechazo al usuario supervisor",
                          "La contrasena de la API y la de Guacamole no coinciden. "
                          "Relanza el rol api de Ansible.")
        return None, ("Guacamole respondio %d" % e.code, "Revisa el contenedor guacamole_web.")
    except Exception as e:
        guac_invalidar()
        return None, ("No se pudo hablar con Guacamole", str(e)[:120])
    return (id_conexion, token, fuente), None


def comprobar_escritorio(nombre_conexion):
    """
    Lo que comprueba el despliegue: que la API sabe encontrar la conexion y
    autenticarse como supervisor. NO devuelve la URL ni el token de Guacamole,
    y quien la llama no audita: no es un acceso de nadie, asi que no debe
    aparecer como tal en el registro de "quien entro a que escritorio".
    """
    preparado, fallo = _preparar_escritorio(nombre_conexion)
    if fallo:
        return None, fallo
    return {"ok": True, "conexion": nombre_conexion}, None


def escritorio(nombre_conexion, host_peticion):
    """
    Devuelve la URL lista para abrir el escritorio de esa conexion.

    El host se toma de la cabecera Host de la peticion: el telefono ya sabe por
    que direccion alcanza la instancia, asi que no hay que configurarla dos
    veces ni adivinar la IP publica desde dentro de la VPC (donde no se ve).
    """
    preparado, fallo = _preparar_escritorio(nombre_conexion)
    if fallo:
        return None, fallo
    id_conexion, token, fuente = preparado

    # host_peticion llega como "1.2.3.4:8000". Se le quita el puerto de la API
    # y se le pone el del portal.
    solo_host = host_peticion.split(":")[0] if host_peticion else obtener_ip_privada()
    base = (GUAC_URL_PUBLICA.rstrip("/") if GUAC_URL_PUBLICA else
            "http://%s:%s/guacamole" % (solo_host, GUAC_PUERTO_PUBLICO))

    cliente = identificador_cliente(id_conexion, fuente)
    return {
        "conexion": nombre_conexion,
        "id": id_conexion,
        "url": "%s/#/client/%s?token=%s" % (base, cliente, urllib.parse.quote(token)),
        "portal": base,
        "vence_en": GUAC_VIDA_SEG,
    }, None


# ---------------------------------------------------------------- control de sesiones
#
# Requerimiento "Control de sesiones y roles diferenciados": el maestro puede
# observar, retirar o congelar la sesion de un alumno.
#
# OBSERVAR no tiene endpoint propio, y no le hace falta. La conexion de solo
# lectura "<conexion> (observar)" ya existe en Guacamole -la crea el rol
# docker_stack con read-only=true- y se abre con el endpoint /escritorio de
# siempre. Lo unico que cambia es la accion que se anota en la auditoria, y eso
# lo decide accion_de_conexion(): "observar" (solo lectura), "controlar" (abrir
# el escritorio de OTRA persona con control) o "acceso" (entrar al propio).

USUARIOS_LAB = [u for u in os.environ.get("AR_USUARIOS", "").split(",") if u]
SUFIJO_OBSERVAR = os.environ.get("AR_SUFIJO_OBSERVAR", " (observar)")
CONEXIONES_USUARIO = {}
for asignacion in os.environ.get("AR_CONEXIONES_USUARIO", "").split(","):
    if "=" not in asignacion:
        continue
    conexion, usuario = asignacion.split("=", 1)
    if conexion.strip() and usuario.strip():
        CONEXIONES_USUARIO[conexion.strip()] = usuario.strip()

# Los nombres de usuario llegan por la URL y acaban en comandos y en SQL. Se
# validan contra esto antes de usarlos en cualquier sitio: sh() de este modulo
# ejecuta con shell=True, asi que un nombre con punto y coma seria inyeccion de
# comandos.
_NOMBRE_VALIDO = re.compile(r"^[a-z][a-z0-9_-]{0,31}$")


def nombre_usuario_ok(nombre):
    return bool(nombre) and bool(_NOMBRE_VALIDO.match(nombre))


def accion_de_conexion(nombre_conexion, identidad=None):
    """
    Que se anota en la auditoria cuando alguien abre un escritorio.

      observar   la conexion de solo lectura ("<conexion> (observar)").
      controlar  una conexion normal que es de OTRA persona: el maestro (o el
                 administrador) toma el control del escritorio de un alumno.
                 Es el unico camino por el que se controla un escritorio ajeno:
                 no existe un endpoint de "controlar", se abre la conexion
                 normal con /escritorio, y por eso es aqui donde se registra.
      acceso     el resto: cada quien entrando a su propio escritorio.

    Sin identidad (o sin propietario conocido para la conexion) no se puede
    afirmar que sea un control ajeno, y se queda en "acceso".
    """
    if SUFIJO_OBSERVAR.strip().lower() in nombre_conexion.lower():
        return "observar"
    propietario = CONEXIONES_USUARIO.get(nombre_conexion)
    if identidad and propietario:
        # Una sesion de Guacamole se llama como su cuenta; un JWT de Supabase
        # no es cuenta de Guacamole, asi que nunca es "el propietario".
        quien = identidad.get("usuario") if identidad.get("origen", "sesion") == "sesion" else None
        if quien != propietario:
            return "controlar"
    return "acceso"


def guac_peticion(metodo, ruta, cuerpo=None):
    """
    Llamada autenticada a la API REST de Guacamole.

    Devuelve (ok, datos_o_mensaje). El token se renueva solo: si Guacamole
    contesta 401 porque caduco, se invalida el cacheado y se reintenta una vez.
    Sin ese reintento, expulsar a un alumno fallaria de forma aparentemente
    aleatoria cada GUAC_VIDA_SEG.
    """
    for intento in (1, 2):
        try:
            token, fuente = guac_sesion()
        except Exception as e:
            return False, "No se pudo autenticar contra Guacamole: %s" % e

        url = "%s/api/session/data/%s/%s?%s" % (
            GUAC_INTERNA.rstrip("/"), urllib.parse.quote(fuente),
            ruta.lstrip("/"), urllib.parse.urlencode({"token": token}))

        datos = None
        cabeceras = {}
        if cuerpo is not None:
            datos = json.dumps(cuerpo).encode("utf-8")
            cabeceras["Content-Type"] = "application/json"

        peticion = urllib.request.Request(url, data=datos, headers=cabeceras,
                                          method=metodo)
        try:
            with urllib.request.urlopen(peticion, timeout=12) as r:
                crudo = (r.read() or b"").decode("utf-8")
            return True, (json.loads(crudo) if crudo.strip() else {})
        except urllib.error.HTTPError as e:
            if e.code == 401 and intento == 1:
                guac_invalidar()
                continue
            return False, "Guacamole respondio %s" % e.code
        except (urllib.error.URLError, OSError, ValueError) as e:
            return False, "Error hablando con Guacamole: %s" % e

    return False, "No se pudo completar la peticion a Guacamole"


def sql_escribir(consulta, timeout=12):
    """
    Como sql(), pero para sentencias que modifican. Devuelve True/False.

    El SQL va por STDIN por el mismo motivo que en sql(): incrustarlo en la
    linea de comandos obliga a anidar tres niveles de comillas y una comilla
    dentro del SQL cierra el sh -c antes de tiempo.
    """
    cmd = ["docker", "exec", "-i", "guacamole_db", "sh", "-c",
           'exec mariadb -uroot -p"$MYSQL_ROOT_PASSWORD" ' + BASE_GUAC]
    try:
        r = subprocess.run(cmd, input=consulta, capture_output=True,
                           text=True, timeout=timeout)
        return r.returncode == 0
    except Exception:
        return False


def usuario_existe(nombre):
    return bool(sql("SELECT 1 FROM guacamole_entity WHERE name = '%s' "
                    "AND type = 'USER';" % nombre))


def cuenta_habilitada(nombre, habilitada):
    """
    Habilita o bloquea la cuenta del alumno en Guacamole.

    Por SQL y no por la API REST porque "disabled" vive en guacamole_user y la
    API lo expone como atributo del usuario en un PUT del objeto completo: un
    envio parcial borraria el resto de sus atributos.
    """
    return sql_escribir(
        "UPDATE guacamole_user u "
        "JOIN guacamole_entity e ON e.entity_id = u.entity_id "
        "SET u.disabled = %d "
        "WHERE e.name = '%s' AND e.type = 'USER';"
        % (0 if habilitada else 1, nombre))


def sesiones_activas_de(usuario=None):
    """
    Conexiones activas segun la API REST de Guacamole, filtradas por usuario.

    Se usa la API y NO guacamole_connection_history: el historial deja sesiones
    fantasma (filas con end_date nulo de sesiones ya muertas) y con eso se
    intentaria cerrar una sesion que no existe.
    """
    ok, activas = guac_peticion("GET", "activeConnections")
    if not ok or not isinstance(activas, dict):
        return []

    salida = []
    for identificador, datos in activas.items():
        if usuario and datos.get("username") != usuario:
            continue
        salida.append({"id": identificador,
                       "usuario": datos.get("username"),
                       "conexion": datos.get("connectionIdentifier")})
    return salida


def cerrar_sesiones(ids):
    if not ids:
        return True, 0
    parche = [{"op": "remove", "path": "/" + str(i)} for i in ids]
    ok, resultado = guac_peticion("PATCH", "activeConnections", parche)
    return ok, (len(ids) if ok else resultado)


def expulsar(actor, usuario, motivo=None):
    """
    Retira y bloquea a un alumno.

    EL ORDEN ES CRITICO Y LO FIJA EL REQUERIMIENTO: primero se bloquea la
    cuenta, despues se corta la conexion. Al reves, el alumno se reconecta en
    el intervalo entre ambas acciones y la expulsion no surte efecto.

    El escritorio NO se toca: sigue vivo con el trabajo del alumno tal como
    estaba, para que el maestro pueda revisarlo por la conexion de
    observacion. Eso tambien lo pide el requerimiento.
    """
    if not usuario_existe(usuario):
        return None, ("Ese usuario no existe en Guacamole", usuario)

    # 1. Bloquear la cuenta.
    if not cuenta_habilitada(usuario, False):
        return None, ("No se pudo bloquear la cuenta",
                      "La conexion NO se corto: el alumno podria reconectarse.")

    # 2. Ahora si, cerrar lo que tenga abierto.
    activas = sesiones_activas_de(usuario=usuario)
    ok, resultado = cerrar_sesiones([s["id"] for s in activas])

    auditar(actor, "expulsar", usuario, motivo)

    return {
        "usuario": usuario,
        "cuenta": "bloqueada",
        "sesiones_cerradas": resultado if ok else 0,
        "escritorio": "sigue activo para que el maestro pueda revisarlo",
        "aviso": None if ok else
                 "Cuenta bloqueada, pero no se pudo cerrar la sesion: %s" % resultado,
    }, None


def readmitir(actor, usuario):
    """Deshace la expulsion. Sin esto solo se revierte entrando al SQL."""
    if not usuario_existe(usuario):
        return None, ("Ese usuario no existe en Guacamole", usuario)
    if not cuenta_habilitada(usuario, True):
        return None, ("No se pudo desbloquear la cuenta", usuario)
    auditar(actor, "salida", usuario, "readmitido")
    return {"usuario": usuario, "cuenta": "habilitada"}, None


def congelar(actor, usuario, congelar_ahora=True):
    """
    Suspende o reanuda el escritorio completo de un usuario.

    systemctl freeze detiene TODOS los procesos del cgroup de la unidad, GNS3
    incluido, sin matarlos: al reanudar siguen exactamente donde estaban.
    Requiere systemd 246 o superior; Ubuntu 22.04 trae 249.

    Un escritorio congelado no responde a nadie, tampoco al maestro que lo
    observa. Es lo esperado, y conviene avisarlo en la interfaz antes de
    ejecutarlo.
    """
    if USUARIOS_LAB and usuario not in USUARIOS_LAB:
        return None, ("Ese usuario no tiene escritorio en esta instancia",
                      usuario)

    unidad = "vncserver-%s.service" % usuario

    # Lista, no sh(): sh() ejecuta con shell=True y aqui entra un nombre que
    # viene de la peticion. Ya se valido con nombre_usuario_ok, pero no se
    # depende de una sola barrera.
    try:
        estado = subprocess.run(["systemctl", "is-active", unidad],
                                capture_output=True, text=True, timeout=10)
    except Exception as e:
        return None, ("No se pudo consultar el escritorio", str(e)[:200])

    if estado.stdout.strip() != "active":
        return None, ("El escritorio no esta activo",
                      "%s esta %s" % (unidad, estado.stdout.strip() or "inactivo"))

    accion = "freeze" if congelar_ahora else "thaw"
    try:
        r = subprocess.run(["systemctl", accion, unidad],
                           capture_output=True, text=True, timeout=20)
    except Exception as e:
        return None, ("No se pudo %s el escritorio" % accion, str(e)[:200])

    if r.returncode != 0:
        return None, ("No se pudo %s el escritorio" % accion,
                      (r.stderr or "").strip()[:200])

    congelado = subprocess.run(
        ["systemctl", "show", unidad, "-p", "FreezerState", "--value"],
        capture_output=True, text=True, timeout=10).stdout.strip()

    auditar(actor, "congelar", usuario,
            None if congelar_ahora else "descongelar")

    return {
        "usuario": usuario,
        "unidad": unidad,
        "estado_congelacion": congelado or ("frozen" if congelar_ahora else "running"),
        "nota": ("Nadie puede ver este escritorio hasta descongelarlo, "
                 "tampoco el maestro") if congelar_ahora else None,
    }, None


# ---------------------------------------------------------------- alertas

# Cuatro niveles, expresados con el campo "tono" que la API ya mandaba:
#   crit -> Critico      warn -> Atencion      (cuentan en la campana)
#   mute -> Informativo  ok   -> Normal        (no cuentan)
# No hay un campo aparte: un segundo campo podria contradecir al tono. Solo
# Atencion y Critico son incidencias con ciclo de vida y se guardan.
TONOS_CON_CICLO = ("warn", "crit")
_RANGO_TONO = {"mute": 0, "warn": 1, "crit": 2}


def alertas(res, svc, ses):
    """
    Condiciones que se cumplen AHORA, sin memoria. Cada una lleva una "clave"
    estable que identifica la CONDICION y no su redaccion: el texto lleva el
    porcentaje dentro ("llego al 85%") y cambia en cada lectura, asi que usarlo
    como identidad crearia un aviso nuevo por cada punto.
    """
    out = []

    # Un dato que no se pudo leer viene AUSENTE en res (ver recursos): no
    # cuenta como 0 %, simplemente no genera aviso de ese recurso.
    ram = res["memoria"].get("por_ciento")
    if ram is None:
        pass
    elif ram >= UMBRAL["ram_crit"]:
        out.append(("memoria", "alta", "crit", "La memoria llego al %s%%" % ram,
                    "Cierra escritorios que no se esten usando. Por encima de este punto el sistema empieza a matar procesos."))
    elif ram >= UMBRAL["ram_warn"]:
        out.append(("memoria", "alta", "warn", "La memoria llego al %s%%" % ram,
                    "Revisa si hay escritorios que puedas cerrar antes de que entren mas personas."))

    cpu = res["cpu"].get("por_ciento")
    if cpu is None:
        pass
    elif cpu >= UMBRAL["cpu_crit"]:
        out.append(("cpu", "alta", "crit", "El procesador esta al %s%%" % cpu,
                    "Todo va a ir lento. Suele ser una topologia de GNS3 muy grande."))
    elif cpu >= UMBRAL["cpu_warn"]:
        out.append(("cpu", "media", "warn", "El procesador esta al %s%%" % cpu,
                    "Vigila si se mantiene asi varios minutos."))

    d = res["disco"].get("por_ciento")
    if d is not None and d >= UMBRAL["disco_warn"]:
        out.append(("disco",
                    "alta" if d >= UMBRAL["disco_crit"] else "media",
                    "crit" if d >= UMBRAL["disco_crit"] else "warn",
                    "El disco esta al %s%%" % d,
                    "Si se llena, MariaDB deja de escribir y nadie puede entrar."))

    for s in svc:
        clave = "servicio:%s" % (s.get("clave") or s["nombre"])
        if s["estado"] == "crit":
            out.append((clave, "alta", "crit", "%s: %s" % (s["nombre"], s["estado_texto"].lower()),
                        "Sin este servicio el laboratorio no funciona. Avisa al equipo tecnico."))
        elif s["estado"] == "warn":
            out.append((clave, "media", "warn", "%s: %s" % (s["nombre"], s["estado_texto"].lower()),
                        "Vuelve a revisar en unos minutos; puede normalizarse solo."))

    # "activas" ausente = no se pudo leer (plazo del estado): ni aviso ni
    # "Todo funciona bien" sobre un dato que no se tiene.
    libres = (ses["limite"] - ses["activas"]) if "activas" in ses else None
    if libres is None:
        pass
    elif libres <= 0:
        out.append(("escritorios", "alta", "warn", "No quedan escritorios libres",
                    "Los siguientes alumnos tendran que esperar a que alguien salga."))
    elif libres == 1:
        out.append(("escritorios", "baja", "mute", "Queda 1 escritorio libre",
                    "Sin accion necesaria. Solo para que lo tengas presente."))

    if not out and libres is not None:
        out.append(("normal", "baja", "ok", "Todo funciona bien",
                    "No hay nada pendiente por revisar."))

    # "estado" dice si el aviso es una incidencia pendiente. Atencion y
    # Critico son "abierta" aqui y despues sincronizar_avisos les pone su
    # estado real (abierta/reconocida) segun el historial. Informativo y
    # Normal no son incidencias: son "informativa", no se guardan, no se
    # reconocen y no cuentan en la campana.
    return [{"clave": c, "nivel": n, "tono": t, "que": q, "consejo": a,
             "estado": "abierta" if t in TONOS_CON_CICLO else "informativa"}
            for c, n, t, q, a in out]


# ---------------------------------------------------------------- historial de avisos
#
# Maquina de estados (una fila por incidencia):
#
#   (condicion nueva) --> abierta --(persona)--> reconocida
#        abierta / reconocida --(la condicion deja de cumplirse)--> resuelta
#        reconocida --(la condicion EMPEORA)--> abierta
#
# Identidad: la clave de la condicion. Un indice unico PARCIAL sobre
# (clave) WHERE estado != 'resuelta' hace imposible, a nivel de base de
# datos, tener dos avisos pendientes de la misma condicion.
#
# Regla de reapertura: si una condicion reconocida empeora (Atencion ->
# Critico) vuelve a "abierta". Quien la reconocio vio un problema de cierta
# gravedad; uno peor es una situacion nueva que nadie ha visto, y dejarla
# silenciada ocultaria justo lo que mas importa. Si mejora, sigue reconocida.

_avisos_lock = threading.Lock()
_AVISOS_ESQUEMA = """
CREATE TABLE IF NOT EXISTS avisos (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    clave TEXT NOT NULL,
    estado TEXT NOT NULL CHECK (estado IN ('abierta', 'reconocida', 'resuelta')),
    tono TEXT NOT NULL,
    nivel TEXT NOT NULL,
    que TEXT NOT NULL,
    consejo TEXT NOT NULL,
    desde INTEGER NOT NULL,
    hasta INTEGER,
    reconocida_por TEXT,
    reconocida_en INTEGER
);
CREATE UNIQUE INDEX IF NOT EXISTS avisos_un_pendiente
    ON avisos (clave) WHERE estado != 'resuelta';
CREATE INDEX IF NOT EXISTS avisos_por_estado ON avisos (estado, id);
"""
_AVISOS_COLUMNAS = ("id", "clave", "estado", "tono", "nivel", "que", "consejo",
                    "desde", "hasta", "reconocida_por", "reconocida_en")
_avisos_ultimo_fallo = 0.0
_avisos_podado = False


class HistorialNoDisponible(Exception):
    pass


def _avisos_conectar():
    # Una conexion por operacion y siempre bajo _avisos_lock: abrir un fichero
    # local cuesta microsegundos y evita compartir una conexion entre hilos.
    # Si el fichero esta roto o el directorio no es escribible, lanza.
    conn = sqlite3.connect(AVISOS_DB, timeout=5)
    try:
        conn.executescript(_AVISOS_ESQUEMA)
    except Exception:
        conn.close()
        raise
    return conn


def _aviso_dict(fila):
    return dict(zip(_AVISOS_COLUMNAS, fila))


def _avisar_fallo_historial(error):
    """Journal, sin tragarse el error y sin inundarlo: la app pregunta cada 10 s."""
    global _avisos_ultimo_fallo
    ahora = time.time()
    if ahora - _avisos_ultimo_fallo >= 300:
        _avisos_ultimo_fallo = ahora
        print("HISTORIAL DE AVISOS NO DISPONIBLE (los avisos siguen "
              "calculandose al vuelo): %s" % error, file=sys.stderr, flush=True)


def _podar_avisos(conn, ahora):
    conn.execute("DELETE FROM avisos WHERE estado = 'resuelta' AND hasta < ?",
                 (ahora - AVISOS_RETENCION_DIAS * 86400,))
    conn.execute(
        "DELETE FROM avisos WHERE estado = 'resuelta' AND id NOT IN "
        "(SELECT id FROM avisos WHERE estado = 'resuelta' "
        "ORDER BY id DESC LIMIT ?)", (AVISOS_MAX_RESUELTOS,))


def _sincronizar(conn, condiciones, ahora):
    """Aplica las condiciones al historial y devuelve las filas pendientes por clave."""
    global _avisos_podado
    pendientes = {f[1]: _aviso_dict(f) for f in conn.execute(
        "SELECT %s FROM avisos WHERE estado != 'resuelta'"
        % ", ".join(_AVISOS_COLUMNAS))}
    activas = {c["clave"]: c for c in condiciones
               if c["tono"] in TONOS_CON_CICLO}
    escribio = False

    for clave, c in activas.items():
        fila = pendientes.get(clave)
        if fila is None:
            conn.execute(
                "INSERT INTO avisos (clave, estado, tono, nivel, que, consejo,"
                " desde) VALUES (?, 'abierta', ?, ?, ?, ?, ?)",
                (clave, c["tono"], c["nivel"], c["que"], c["consejo"], ahora))
            escribio = True
        elif fila["tono"] != c["tono"] or fila["nivel"] != c["nivel"]:
            # Solo se reescribe cuando cambia la gravedad. El texto lleva el
            # porcentaje y cambia a cada lectura: guardarlo siempre
            # significaria una escritura por peticion. El texto guardado es el
            # de la ultima vez que cambio la gravedad; la respuesta en vivo
            # usa siempre el actual.
            empeora = _RANGO_TONO[c["tono"]] > _RANGO_TONO[fila["tono"]]
            if empeora and fila["estado"] == "reconocida":
                conn.execute(
                    "UPDATE avisos SET tono=?, nivel=?, que=?, consejo=?,"
                    " estado='abierta', reconocida_por=NULL,"
                    " reconocida_en=NULL WHERE id=?",
                    (c["tono"], c["nivel"], c["que"], c["consejo"], fila["id"]))
            else:
                conn.execute(
                    "UPDATE avisos SET tono=?, nivel=?, que=?, consejo=?"
                    " WHERE id=?",
                    (c["tono"], c["nivel"], c["que"], c["consejo"], fila["id"]))
            escribio = True

    resolvio = False
    for clave, fila in pendientes.items():
        if clave not in activas:
            conn.execute("UPDATE avisos SET estado='resuelta', hasta=? WHERE id=?",
                         (ahora, fila["id"]))
            escribio = resolvio = True

    if resolvio or not _avisos_podado:
        _podar_avisos(conn, ahora)
        _avisos_podado = True
    if escribio:
        conn.commit()
        pendientes = {f[1]: _aviso_dict(f) for f in conn.execute(
            "SELECT %s FROM avisos WHERE estado != 'resuelta'"
            % ", ".join(_AVISOS_COLUMNAS))}
    else:
        # Cierra la transaccion de la poda. Sin cambios reales es un commit
        # vacio: no toca el fichero.
        conn.commit()
    return pendientes


def avisos_pendientes(condiciones, ahora=None):
    """
    Une las condiciones de ahora con el historial. Devuelve la lista que ven
    las rutas de estado y alertas: los avisos pendientes (abierta/reconocida)
    con su id, estado y desde, mas los informativos.

    Nunca lanza. Si SQLite falla devuelve las condiciones tal cual, como antes
    de que existiera el historial.
    """
    ahora = int(ahora if ahora is not None else time.time())
    try:
        with _avisos_lock:
            conn = _avisos_conectar()
            try:
                pendientes = _sincronizar(conn, condiciones, ahora)
            finally:
                conn.close()
    except Exception as e:
        _avisar_fallo_historial(e)
        return condiciones

    out = []
    for c in condiciones:
        fila = pendientes.get(c["clave"]) if c["tono"] in TONOS_CON_CICLO else None
        if fila is None:
            out.append(c)
            continue
        c = dict(c)
        c.update(id=fila["id"], estado=fila["estado"], desde=fila["desde"],
                 hasta=None, reconocida_por=fila["reconocida_por"],
                 reconocida_en=fila["reconocida_en"])
        out.append(c)
    return out


def avisos_actuales():
    return avisos_pendientes(alertas(recursos(), servicios(), sesiones()))


def historial_avisos(estado=None, limite=50, desde=None):
    """
    Historial para /api/v1/avisos, del mas reciente al mas antiguo. Mismo
    estilo que actividad(): ValueError con un mensaje legible si el filtro no
    vale; HistorialNoDisponible si SQLite no responde.
    """
    estado = (estado or "todas").strip().lower()
    if estado not in ("todas", "pendientes", "abierta", "reconocida", "resuelta"):
        raise ValueError(
            "El estado debe ser todas, pendientes, abierta, reconocida o resuelta")
    try:
        limite = int(limite)
    except (TypeError, ValueError):
        raise ValueError("El limite debe ser un numero entre 1 y 100")
    if not 1 <= limite <= 100:
        raise ValueError("El limite debe estar entre 1 y 100")
    cursor = None
    if desde not in (None, ""):
        try:
            cursor = int(str(desde).strip())
        except ValueError:
            raise ValueError("El cursor desde no es valido")

    where, args = [], []
    if estado == "pendientes":
        where.append("estado != 'resuelta'")
    elif estado != "todas":
        where.append("estado = ?")
        args.append(estado)
    if cursor is not None:
        where.append("id < ?")
        args.append(cursor)
    consulta = "SELECT %s FROM avisos%s ORDER BY id DESC LIMIT ?" % (
        ", ".join(_AVISOS_COLUMNAS),
        (" WHERE " + " AND ".join(where)) if where else "")
    try:
        with _avisos_lock:
            conn = _avisos_conectar()
            try:
                filas = [_aviso_dict(f)
                         for f in conn.execute(consulta, args + [limite + 1])]
            finally:
                conn.close()
    except Exception as e:
        _avisar_fallo_historial(e)
        raise HistorialNoDisponible(str(e))

    hay_mas = len(filas) > limite
    pagina = filas[:limite]
    return {"avisos": pagina, "hay_mas": hay_mas,
            "siguiente_desde": str(pagina[-1]["id"]) if hay_mas else None}


def reconocer_aviso(actor, aviso_id, ahora=None):
    """
    Una persona reconoce un aviso pendiente. Devuelve (datos, None) o
    (None, (codigo_http, error, detalle)). Reconocer uno ya reconocido es
    idempotente (no cambia el momento ni quien) y no se vuelve a auditar.
    """
    ahora = int(ahora if ahora is not None else time.time())
    try:
        with _avisos_lock:
            conn = _avisos_conectar()
            try:
                fila = conn.execute(
                    "SELECT %s FROM avisos WHERE id = ?"
                    % ", ".join(_AVISOS_COLUMNAS), (aviso_id,)).fetchone()
                if fila is None:
                    return None, (404, "Aviso no encontrado",
                                  "No existe un aviso con ese identificador.")
                aviso = _aviso_dict(fila)
                if aviso["estado"] == "resuelta":
                    return None, (409, "El aviso ya esta resuelto",
                                  "La condicion ya no se cumple: no hay nada que reconocer.")
                cambio = aviso["estado"] == "abierta"
                if cambio:
                    conn.execute(
                        "UPDATE avisos SET estado='reconocida',"
                        " reconocida_por=?, reconocida_en=? WHERE id=?",
                        (actor, ahora, aviso_id))
                    conn.commit()
                    aviso.update(estado="reconocida", reconocida_por=actor,
                                 reconocida_en=ahora)
            finally:
                conn.close()
    except Exception as e:
        _avisar_fallo_historial(e)
        return None, (503, "Historial de avisos no disponible",
                      "No se pudo acceder al historial. Intentalo de nuevo.")
    if cambio:
        auditar(actor, "reconocer", "aviso:%d:%s" % (aviso_id, aviso["clave"]))
    return {"aviso": aviso, "cambio": cambio}, None


# ---------------------------------------------------------------- apagado

def apagado(ahora=None):
    """
    Bloque "apagado" de /api/v1/estado: cuando se apagara la instancia.

    Devuelve {} si no hay dato fiable (fichero ausente, corrupto o con valores
    imposibles): la app no dibuja la tarjeta y el resto del estado no se
    entera. Nunca lanza.

    La hora se interpreta en la zona configurada, igual que
    comprobar-apagado.py: la instancia corre en UTC y las 22:30 son de Mexico.
    "activo" es el efecto real: es falso si la configuracion lo desactiva o si
    existe el fichero bandera, porque en ambos casos el apagado no va a pasar.
    """
    try:
        with open(APAGADO_CONFIG, encoding="utf-8") as f:
            cfg = json.load(f)
        hora = cfg["hora"]
        if not re.fullmatch(r"([01][0-9]|2[0-3]):[0-5][0-9]", hora):
            return {}
        hh, mm = int(hora[:2]), int(hora[3:])
        tz = ZoneInfo(cfg["tz"])
        inactividad = cfg["inactividad_min"]
        if type(inactividad) is not int or inactividad <= 0:
            return {}
        bandera = cfg.get("bandera") or "/etc/aula-remota/no-apagar"
        config_activo = cfg.get("activo") is True
        hay_bandera = os.path.exists(bandera)

        ahora = ahora.astimezone(tz) if ahora else datetime.now(tz)
        proximo = datetime.combine(ahora.date(), hora_del_dia(hh, mm), tz)
        if ahora >= proximo:
            # Hoy ya paso: el siguiente es manana a la misma hora local.
            proximo = datetime.combine(
                ahora.date() + timedelta(days=1), hora_del_dia(hh, mm), tz)
        return {
            "activo": config_activo and not hay_bandera,
            "motivo_inactivo": ("bandera" if hay_bandera else
                                None if config_activo else "configuracion"),
            "hora": hora,
            "tz": cfg["tz"],
            "inactividad_min": inactividad,
            "proximo": int(proximo.timestamp()),
            "faltan_seg": int((proximo - ahora).total_seconds()),
        }
    except Exception:
        # OSError, JSON roto, claves ausentes, zona desconocida...
        return {}


# ---------------------------------------------------------------- estado global

def recursos():
    cpu = cpu_por_ciento()
    return {"cpu": {"por_ciento": cpu} if cpu is not None else {},
            "memoria": memoria(), "disco": disco(), "red": red(), "arranque": arranque()}


class CupoAgotado(Exception):
    """Ya hay CUPO_COSTOSO calculos caros en marcha: se responde 503."""


class _Cupo:
    """Reserva un hueco de calculo caro, o lanza CupoAgotado sin esperar."""

    def __enter__(self):
        if not _cupo_costoso.acquire(blocking=False):
            raise CupoAgotado()

    def __exit__(self, *_):
        _cupo_costoso.release()


def con_cupo():
    return _Cupo()


def _estado_calculado():
    with con_cupo():
        # El plazo cuenta desde que HAY cupo: esperar turno no lo gasta.
        _plazo.fin = time.monotonic() + ESTADO_PLAZO_SEG
        _plazo.cortes = 0
        faltan = []
        try:
            def medir(nombre, leer):
                antes = _cortes()
                valor = leer()
                if _cortes() > antes:
                    faltan.append(nombre)
                return valor

            res = medir("recursos", recursos)
            svc = medir("servicios", servicios)
            ses = medir("sesiones", sesiones)
        finally:
            _plazo.fin = None   # alertas y apagado no tienen lecturas externas
        ale = avisos_pendientes(alertas(res, svc, ses))

    incompleto = bool(faltan)
    if any(s["estado"] == "crit" for s in svc) or any(a["tono"] == "crit" for a in ale):
        global_estado, palabra = "crit", "Critico"
    elif (incompleto or any(s["estado"] == "warn" for s in svc)
          or any(a["tono"] == "warn" for a in ale)):
        global_estado, palabra = "warn", "Atencion"
    else:
        global_estado, palabra = "ok", "Operativo"

    if incompleto and not any(a["tono"] in TONOS_CON_CICLO for a in ale):
        mensaje = ("El servidor tardo demasiado en contestar y el estado esta "
                   "incompleto. Lo que falta aparece como Sin datos; vuelve a "
                   "revisar en unos segundos.")
    elif global_estado == "ok":
        mensaje = "Todo funciona bien. No hay nada pendiente por revisar."
    else:
        mensaje = ale[0]["que"] + ". " + ale[0]["consejo"]

    estado = {
        "generado": int(time.time()),
        "estado": global_estado,
        "estado_texto": palabra,
        "mensaje": mensaje,
        "recursos": res,
        "servicios": svc,
        "sesiones": ses,
        "alertas": ale,
        "apagado": apagado(),
    }
    if incompleto:
        # Solo aparece cuando es verdad: sin estas dos claves el estado esta
        # completo, igual que antes de existir el plazo.
        estado["incompleto"] = True
        estado["faltan"] = faltan
    return estado


_estado_cache = {"valor": None, "t": 0.0, "inv": 0}
_estado_cache_lock = threading.Lock()
# Ultimo calculo INCOMPLETO. No es cache: nadie lo recibe si llega despues de
# que terminara. Solo sirve a quien ya estaba esperando el cerrojo mientras se
# calculaba, para que esa cola no vuelva a gastar otros 9 s cada uno.
_estado_parcial = {"valor": None, "t": 0.0, "gen": 0, "inv": 0}


# Contador de invalidaciones con su PROPIO cerrojo, corto. invalidar_estado()
# no puede tomar _estado_cache_lock: ese se mantiene durante todo un calculo
# (hasta ~9 s) y un POST que ya termino tendria que esperarlo para contestar.
_invalidaciones_lock = threading.Lock()
_invalidaciones = 0


def _invalidaciones_actuales():
    with _invalidaciones_lock:
        return _invalidaciones


def invalidar_estado():
    """Tras una accion (expulsar, congelar...) el siguiente /estado se recalcula:
    la app repinta al recibir el 200 y no puede ver el estado de antes.

    Solo sube un contador (sin esperar a ningun calculo). estado_completo()
    ignora lo guardado con un contador anterior y no guarda lo que calculo
    mientras se invalidaba."""
    global _invalidaciones
    with _invalidaciones_lock:
        _invalidaciones += 1
    # Limpieza oportunista: si nadie esta calculando se vacia ya; si lo hay, no
    # se espera (el contador basta para que nada viejo se sirva ni se guarde).
    if _estado_cache_lock.acquire(blocking=False):
        try:
            _estado_cache.update(valor=None, t=0.0)
            _estado_parcial.update(valor=None, t=0.0)
        finally:
            _estado_cache_lock.release()


def estado_completo():
    """
    Estado global con una cache de ESTADO_CACHE_SEG segundos.

    El cerrojo se mantiene mientras se calcula, asi que si llegan varias
    peticiones a la vez calcula UNA y las demas reciben ese resultado: nunca hay
    mas de un calculo del estado en marcha. Si calcular falla, no se guarda
    nada y nadie recibe un dato viejo en su lugar.

    Si el plazo global (ESTADO_PLAZO_SEG) se agota, lo que no se alcanzo a leer
    va ausente / "Sin datos" y la respuesta lleva "incompleto": true y "faltan"
    (bloques afectados). Esa respuesta NO se guarda en la cache.

    La respuesta lleva siempre "generado" (cuando se midio), "edad_seg" (cuanto
    hace de eso al responder) y "desde_cache": un dato servido de la cache se
    dice que lo es, nunca se hace pasar por una lectura de ahora.
    """
    # Generacion de parciales al llegar: si al obtener el cerrojo ha cambiado,
    # un calculo (incompleto) termino mientras yo esperaba. Se compara un
    # contador y no una hora: el reloj monotonico de Windows tiene ~15 ms de
    # resolucion y dos instantes distintos pueden salir iguales.
    generacion = _estado_parcial["gen"]
    with _estado_cache_lock:
        ahora = time.monotonic()
        edad = ahora - _estado_cache["t"]
        inv = _invalidaciones_actuales()
        if (_estado_cache["valor"] is not None and _estado_cache["inv"] == inv
                and 0 <= edad < ESTADO_CACHE_SEG):
            return dict(_estado_cache["valor"], desde_cache=True,
                        edad_seg=round(edad, 1))
        parcial = _estado_parcial["valor"]
        if (parcial is not None and _estado_parcial["gen"] != generacion
                and _estado_parcial["inv"] == inv):
            # Termino mientras yo esperaba el cerrojo: es la medicion que me
            # toca, no una vieja. Dice que es incompleta y de hace cuanto.
            return dict(parcial, desde_cache=True,
                        edad_seg=round(ahora - _estado_parcial["t"], 1))
        valor = _estado_calculado()
        if _invalidaciones_actuales() != inv:
            # Una accion invalido mientras se calculaba: este valor puede ser
            # anterior a ella. Se responde a quien lo pidio, pero no se guarda.
            _estado_cache.update(valor=None, t=0.0)
            _estado_parcial.update(valor=None, t=0.0)
        elif valor.get("incompleto"):
            # Un estado incompleto no se cachea como bueno: la siguiente
            # peticion vuelve a medir en vez de heredar los huecos.
            _estado_cache.update(valor=None, t=0.0)
            _estado_parcial.update(valor=valor, t=time.monotonic(),
                                   gen=_estado_parcial["gen"] + 1, inv=inv)
        else:
            _estado_cache.update(valor=valor, t=time.monotonic(), inv=inv)
            _estado_parcial.update(valor=None, t=0.0)
    return dict(valor, desde_cache=False, edad_seg=0.0)


# ---------------------------------------------------------------- HTTP

class Handler(BaseHTTPRequestHandler):
    server_version = "AulaRemotaAPI/1.0"

    def log_message(self, fmt, *args):
        pass  # sin log de acceso: no aporta y llena el journal

    def _json(self, codigo, cuerpo):
        datos = json.dumps(cuerpo, ensure_ascii=False).encode("utf-8")
        self.send_response(codigo)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(datos)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(datos)

    def handle_one_request(self):
        _contexto.identidad = None
        try:
            super().handle_one_request()
        finally:
            _contexto.identidad = None

    def _identidad(self, vivo=False):
        """Identidad del Bearer o None. Si era un JWT que no se acepto, deja el
        motivo en self._fallo_identidad para responder con el codigo justo."""
        self._fallo_identidad = None
        cabecera = self.headers.get("Authorization", "")
        if not cabecera.startswith("Bearer "):
            return None
        try:
            return identidad_token(cabecera[7:], vivo=vivo)
        except ErrorIdentidad as e:
            self._fallo_identidad = e
            return None

    def _autenticar(self, metodo, ruta, consulta):
        """
        Autentica y comprueba el permiso de la ruta (mapa PERMISO_RUTA).
        Devuelve la identidad, o None si YA respondio el error. Las acciones
        sensibles consultan a Supabase en vivo; Supabase caido -> 503 y se
        rechaza, nunca se permite por no poder comprobar.
        """
        clave = (metodo, ruta)
        permiso = PERMISO_RUTA.get(clave)
        identidad = self._identidad(vivo=clave in RUTAS_SENSIBLES or metodo == "POST")
        if identidad is None:
            fallo = self._fallo_identidad
            if fallo is None:
                self._json(401, {"error": "Token invalido o ausente"})
                return None
            return self._rechazo_jwt(fallo, clave, consulta)
        _contexto.identidad = identidad
        if permiso is None:
            # Ruta desconocida: como antes, un POST exige maestro antes del 404.
            if metodo == "POST" and not puede_controlar(identidad):
                self._json(403, {"error": "Permiso insuficiente",
                                 "detalle": "Esta accion requiere una cuenta de maestro o administrador."})
                return None
            return identidad
        if not tiene_permiso(identidad, permiso):
            if identidad.get("origen") in ("jwt", "servicio"):
                self._auditar_rechazo(identidad, clave, consulta, "sin_permiso")
                detalle = "Tu cuenta no tiene el permiso %s." % permiso
            else:
                detalle = "Esta accion requiere una cuenta de maestro o administrador."
            self._json(403, {"error": "Permiso insuficiente", "detalle": detalle,
                             "motivo": "sin_permiso"})
            return None
        return identidad

    def _auditar_rechazo(self, identidad, clave, consulta, motivo):
        accion = ACCION_RECHAZO.get(clave)
        if accion is None:
            return
        objetivo = ((consulta.get("usuario") or consulta.get("conexion")
                     or consulta.get("id") or [clave[1]])[0])
        auditar(actor_de(identidad), accion, objetivo, motivo, "rechazado")

    def _rechazo_jwt(self, fallo, clave, consulta):
        """Responde a un JWT no aceptado. 401 identidad, 403 permiso, 503 no se
        pudo comprobar. Solo se audita si la firma ya era valida (hay uuid)."""
        if fallo.usuario_id:
            conocida = {"usuario": fallo.correo or fallo.usuario_id,
                        "correo": fallo.correo, "usuario_id": fallo.usuario_id}
            _contexto.identidad = conocida
            self._auditar_rechazo(conocida, clave, consulta, fallo.motivo)
        if fallo.codigo_http == 503:
            print("AUTORIZACION: no se pudo comprobar (%s)" % fallo.motivo,
                  file=sys.stderr, flush=True)
        titulos = {401: "Token invalido o ausente", 403: "Acceso denegado",
                   503: "No se pudo comprobar el permiso"}
        self._json(fallo.codigo_http,
                   {"error": titulos.get(fallo.codigo_http, "Acceso denegado"),
                    "detalle": fallo.detalle, "motivo": fallo.motivo})
        return None

    def _ip_cliente(self):
        ip = self.client_address[0]
        try:
            peer = ipaddress.ip_address(ip)
        except ValueError:
            return ip
        # Solo se mira X-Forwarded-For si quien conecta es Caddy (loopback o su
        # red de Docker). Caddy SUSTITUYE la cabecera por la IP que ve
        # (header_up en el Caddyfile), asi que el elemento bueno es el ULTIMO:
        # lo que haya escrito el cliente queda a la izquierda y no cuenta.
        if _peer_confiable(peer):
            # get_all(): con varias lineas X-Forwarded-For, .get() devolveria la
            # PRIMERA (la del cliente). Vale el ultimo elemento de la ultima
            # linea, sin depender de que el proxy sustituya todas.
            lineas = self.headers.get_all("X-Forwarded-For") or [""]
            reenviada = lineas[-1].rsplit(",", 1)[-1].strip()
            if reenviada:
                try:
                    return str(ipaddress.ip_address(reenviada))
                except ValueError:
                    pass
        return str(peer)

    def _leer_json(self, maximo=8192):
        if self.headers.get("Content-Type", "").split(";", 1)[0].strip().lower() != "application/json":
            raise ValueError("Content-Type debe ser application/json")
        try:
            largo = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            raise ValueError("Content-Length no es valido")
        if largo <= 0 or largo > maximo:
            raise ValueError("El cuerpo JSON esta vacio o es demasiado grande")
        try:
            datos = json.loads(self.rfile.read(largo).decode("utf-8"))
        except (UnicodeError, ValueError):
            raise ValueError("El cuerpo no contiene JSON valido")
        if not isinstance(datos, dict):
            raise ValueError("El cuerpo JSON debe ser un objeto")
        return datos

    def _iniciar_sesion(self):
        ip = self._ip_cliente()
        try:
            cuerpo = self._leer_json()
        except ValueError as e:
            return self._json(400, {"error": "Peticion no valida",
                                    "detalle": str(e)})

        usuario = cuerpo.get("usuario")
        contrasena = cuerpo.get("contrasena")
        if (not isinstance(usuario, str) or not nombre_usuario_ok(usuario)
                or not isinstance(contrasena, str) or not contrasena):
            return self._json(400, {
                "error": "Usuario o contrasena no validos",
                "detalle": "Completa ambos campos con valores validos.",
            })

        # El bloqueo es de la pareja (ip, usuario): otro usuario de la misma IP
        # no se ve afectado por las contrasenas mal escritas de otro.
        objetivo = "api:sesion desde %s" % ip   # la IP ya saneada por _ip_cliente
        if login_bloqueado(ip, usuario):
            auditar(usuario, "acceso", objetivo, "bloqueado", "rechazado")
            return self._json(429, {
                "error": "Demasiados intentos",
                "detalle": "Espera 5 minutos antes de volver a intentarlo.",
            })

        identidad = autenticar_usuario(usuario, contrasena)
        if not identidad:
            # Nunca va la contrasena ni su hash: solo quien, desde donde y por que.
            auditar(usuario, "acceso", objetivo, "credenciales", "rechazado")
            bloqueado = registrar_fallo_login(ip, usuario)
            if bloqueado:
                return self._json(429, {
                    "error": "Demasiados intentos",
                    "detalle": "Espera 5 minutos antes de volver a intentarlo.",
                })
            return self._json(401, {
                "error": "No se pudo iniciar sesion",
                "detalle": "El usuario o la contrasena no son correctos.",
            })

        limpiar_fallos_login(ip, usuario)
        auditar(identidad["usuario"], "acceso", objetivo)
        return self._json(200, crear_sesion_temporal(identidad))

    def do_GET(self):
        partido = urllib.parse.urlparse(self.path)
        ruta = partido.path.rstrip("/") or "/"
        consulta = urllib.parse.parse_qs(partido.query)

        if ruta in ("/salud", "/api/v1/salud"):
            return self._json(200, {"ok": True, "servicio": "aula-remota-api"})

        identidad = self._autenticar("GET", ruta, consulta)
        if identidad is None:
            return

        try:
            if ruta in ("/api/v1/estado", "/"):
                return self._json(200, estado_completo())
            if ruta == "/api/v1/recursos":
                return self._json(200, recursos())
            if ruta == "/api/v1/servicios":
                with con_cupo():
                    return self._json(200, {"servicios": servicios()})
            if ruta == "/api/v1/sesiones":
                with con_cupo():
                    return self._json(200, sesiones())
            if ruta == "/api/v1/alertas":
                with con_cupo():
                    return self._json(200, {"alertas": avisos_actuales()})
            if ruta == "/api/v1/avisos":
                try:
                    return self._json(200, historial_avisos(
                        estado=(consulta.get("estado") or [None])[0],
                        limite=(consulta.get("limite") or [50])[0],
                        desde=(consulta.get("desde") or [None])[0],
                    ))
                except ValueError as e:
                    return self._json(400, {"error": "Filtro no valido",
                                            "detalle": str(e)})
                except HistorialNoDisponible:
                    return self._json(503, {
                        "error": "Historial de avisos no disponible",
                        "detalle": "Los avisos de ahora siguen funcionando; el historial no."})
            if ruta == "/api/v1/actividad":
                try:
                    return self._json(200, actividad(
                        desde=(consulta.get("desde") or [None])[0],
                        tipo=(consulta.get("tipo") or [None])[0],
                        limite=(consulta.get("limite") or [50])[0],
                    ))
                except ValueError as e:
                    return self._json(400, {"error": "Filtro no valido",
                                            "detalle": str(e)})
            if ruta == "/api/v1/comprobar-escritorio":
                nombre = (consulta.get("conexion") or [""])[0]
                if not nombre:
                    return self._json(400, {"error": "Falta el parametro conexion"})
                datos, fallo = comprobar_escritorio(nombre)
                if fallo:
                    return self._json(502, {"error": fallo[0], "detalle": fallo[1]})
                return self._json(200, datos)
            if ruta == "/api/v1/escritorio":
                nombre = (consulta.get("conexion") or [""])[0]
                if not nombre:
                    return self._json(400, {"error": "Falta el parametro conexion"})
                if not puede_abrir_escritorio(identidad, nombre):
                    return self._json(403, {
                        "error": "Permiso insuficiente",
                        "detalle": "Tu cuenta no puede abrir ese escritorio.",
                    })
                datos, fallo = escritorio(nombre, self.headers.get("Host", ""))
                if fallo:
                    return self._json(502, {"error": fallo[0], "detalle": fallo[1]})
                # Este endpoint devuelve una URL con un token de Guacamole ya
                # incrustado: entregarla ES dar acceso al escritorio, asi que
                # es el punto donde corresponde dejar constancia. Solo se
                # anota el nombre de la conexion; el token no se registra
                # nunca, por la restriccion del requerimiento.
                auditar(actor_de(identidad), accion_de_conexion(nombre, identidad),
                        nombre)
                return self._json(200, datos)
        except CupoAgotado:
            # Demasiados calculos caros a la vez: se pide reintentar en vez de
            # apilar procesos hijos dentro del limite de memoria de la unit.
            return self._json(503, {
                "error": "Servidor ocupado",
                "detalle": "Hay varias lecturas del estado en curso. Reintenta en unos segundos."})
        except Exception as e:
            return self._json(500, {"error": "Fallo al recoger datos", "detalle": str(e)[:200]})

        self._json(404, {"error": "Ruta no encontrada"})

    def _reconocer_aviso(self, identidad, consulta):
        """
        POST /api/v1/avisos/reconocer?id=N  (el permiso avisos.reconocer ya se
        comprobo en vivo en _autenticar; "quien" del cliente se ignora). 400 id no valido, 404 no existe,
        409 ya resuelto, 503 historial caido, 200 reconocido (o ya lo estaba).
        """
        bruto = (consulta.get("id") or [""])[0]
        if not re.fullmatch(r"[0-9]{1,12}", bruto):
            return self._json(400, {
                "error": "Falta el parametro id o no es valido",
                "detalle": "Es el identificador numerico del aviso."})
        datos, fallo = reconocer_aviso(actor_de(identidad), int(bruto))
        if fallo:
            return self._json(fallo[0], {"error": fallo[1], "detalle": fallo[2]})
        return self._json(200, datos)

    # POST y no GET: estas rutas CAMBIAN el estado del laboratorio. Con GET,
    # cualquier precarga del navegador o reintento automatico de la app podria
    # expulsar a un alumno sin que nadie lo pidiera.
    def do_POST(self):
        partido = urllib.parse.urlparse(self.path)
        ruta = partido.path.rstrip("/") or "/"
        consulta = urllib.parse.parse_qs(partido.query)

        if ruta == "/api/v1/sesion":
            return self._iniciar_sesion()

        identidad = self._autenticar("POST", ruta, consulta)
        if identidad is None:
            return

        if ruta == "/api/v1/avisos/reconocer":
            return self._reconocer_aviso(identidad, consulta)

        rutas = {
            "/api/v1/expulsar":    lambda a, u, m: expulsar(a, u, m),
            "/api/v1/readmitir":   lambda a, u, m: readmitir(a, u),
            "/api/v1/congelar":    lambda a, u, m: congelar(a, u, True),
            "/api/v1/descongelar": lambda a, u, m: congelar(a, u, False),
        }
        if ruta not in rutas:
            return self._json(404, {"error": "Ruta no encontrada",
                                    "validas": sorted(rutas)})

        actor = actor_de(identidad)
        usuario = (consulta.get("usuario") or [""])[0]
        motivo = (consulta.get("motivo") or [None])[0]

        if not nombre_usuario_ok(usuario):
            return self._json(400, {
                "error": "Falta el parametro usuario o no es valido",
                "detalle": "Solo minusculas, digitos, guion y guion bajo"})

        try:
            datos, fallo = rutas[ruta](actor, usuario, motivo)
        except Exception as e:
            return self._json(500, {"error": "Fallo al ejecutar la accion",
                                    "detalle": str(e)[:200]})

        if fallo:
            # 409 y no 500: la peticion estaba bien formada, es el estado del
            # laboratorio el que no permite la accion.
            return self._json(409, {"error": fallo[0], "detalle": fallo[1]})
        # La accion cambio el laboratorio: el siguiente /estado no puede salir
        # de la cache, o la app repintaria el estado de antes de la accion.
        invalidar_estado()
        return self._json(200, datos)


def main():
    if not TOKEN:
        raise SystemExit("AR_API_TOKEN vacio: el servicio no arranca sin token.")
    cpu_por_ciento()  # primera lectura, para que la siguiente tenga delta
    servidor = ThreadingHTTPServer((HOST, PORT), Handler)
    servidor.daemon_threads = True
    print("API de Aula Remota escuchando en %s:%d" % (HOST, PORT), flush=True)
    servidor.serve_forever()


if __name__ == "__main__":
    main()
