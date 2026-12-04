#!/usr/bin/python3
"""
Apagado automatico de la instancia de Aula Remota.

Lo lanza aula-remota-apagado.timer cada pocos minutos. Implementa los dos
mecanismos que pide el requerimiento "Apagado automatico y encendido bajo
demanda":

  1. Apagado programado a una hora fija (por defecto 22:30).
  2. Apagado por inactividad tras N minutos sin sesiones (por defecto 40).

El encendido es responsabilidad de la funcion Lambda, que vive fuera de la
instancia y no tiene nada que ver con este script.

DE DONDE SALE LA ACTIVIDAD
--------------------------
De la API REST de Guacamole (/api/session/data/<fuente>/activeConnections),
NO de la tabla guacamole_connection_history. El requerimiento lo prohibe
expresamente porque el historial deja "sesiones fantasma": filas con end_date
nulo de sesiones que ya murieron (navegador cerrado de golpe, contenedor
reiniciado). Con esa fuente el contador nunca llegaria a cero y la instancia
no se apagaria jamas.

Ojo: la funcion sesiones() de api.py SI usa el historial, a proposito, porque
para el panel interesa que los numeros coincidan con lo que ve el
administrador en la web de Guacamole. Son dos preguntas distintas y por eso
este script no reutiliza ese endpoint.

FALLO SEGURO
------------
Si Guacamole no responde, el estado de actividad es "desconocido" y el script
NO apaga por inactividad: una caida del portal no debe tumbar la maquina. El
apagado por hora si se aplica, porque no depende de poder preguntar nada.

DESACTIVARLO
------------
    sudo touch /etc/aula-remota/no-apagar

Mientras ese fichero exista no se apaga por ningun motivo. Es lo que hay que
hacer antes de una demostracion o una clase larga.
"""

import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from zoneinfo import ZoneInfo


def entorno(fichero):
    """Lee un EnvironmentFile de systemd (KEY=valor) sin ejecutar nada."""
    valores = {}
    try:
        with open(fichero, encoding="utf-8") as f:
            for linea in f:
                linea = linea.strip()
                if not linea or linea.startswith("#") or "=" not in linea:
                    continue
                clave, _, valor = linea.partition("=")
                valores[clave.strip()] = valor.strip().strip('"').strip("'")
    except OSError as e:
        log("No se pudo leer %s: %s" % (fichero, e))
    return valores


def log(mensaje):
    """A stdout: systemd lo recoge en el journal de la unidad."""
    print(mensaje, flush=True)


def leer_int(nombre, defecto):
    try:
        return int(os.environ.get(nombre, defecto))
    except (TypeError, ValueError):
        log("%s no es un entero, uso %s" % (nombre, defecto))
        return int(defecto)


def uptime_segundos():
    with open("/proc/uptime", encoding="ascii") as f:
        return float(f.read().split()[0])


def conexiones_activas(url_base, usuario, password):
    """
    Numero de conexiones activas segun Guacamole, o None si no se pudo saber.

    El token se pide y se descarta en cada ejecucion. No merece la pena
    cachearlo: el script corre cada varios minutos y un token guardado en
    disco seria un secreto mas que vigilar.
    """
    base = url_base.rstrip("/")
    try:
        datos = urllib.parse.urlencode(
            {"username": usuario, "password": password}).encode("utf-8")
        peticion = urllib.request.Request(
            base + "/api/tokens", data=datos,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
            method="POST")
        with urllib.request.urlopen(peticion, timeout=10) as r:
            cuerpo = json.loads(r.read().decode("utf-8"))
        token = cuerpo["authToken"]
        fuente = cuerpo.get("dataSource", "mysql")
    except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
        log("No se pudo autenticar contra Guacamole: %s" % e)
        return None

    try:
        ruta = "%s/api/session/data/%s/activeConnections?%s" % (
            base, urllib.parse.quote(fuente),
            urllib.parse.urlencode({"token": token}))
        with urllib.request.urlopen(ruta, timeout=10) as r:
            activas = json.loads(r.read().decode("utf-8"))
        return len(activas) if isinstance(activas, dict) else 0
    except (urllib.error.URLError, OSError, ValueError) as e:
        log("No se pudo consultar activeConnections: %s" % e)
        return None
    finally:
        # Cortesia: liberar el token en lugar de dejarlo caducar solo.
        try:
            cierre = urllib.request.Request(
                base + "/api/tokens/" + urllib.parse.quote(token),
                method="DELETE")
            urllib.request.urlopen(cierre, timeout=5).close()
        except Exception:
            pass


def marca_actividad(ruta, momento=None):
    if os.environ.get("AR_APAGADO_SIMULAR", "0") in ("1", "true", "yes"):
        return
    try:
        os.makedirs(os.path.dirname(ruta), exist_ok=True)
        with open(ruta, "w", encoding="ascii") as f:
            f.write(str(int(momento if momento is not None else time.time())))
    except OSError as e:
        log("No se pudo escribir %s: %s" % (ruta, e))


def ultima_actividad(ruta):
    try:
        with open(ruta, encoding="ascii") as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return None


def apagar(margen_min, motivo):
    # AR_APAGADO_SIMULAR recorre toda la logica pero no ejecuta shutdown. Lo
    # usa el despliegue para que un error de credenciales o de zona horaria
    # salga en el apply, y no a las 22:30 sin nadie mirando.
    if os.environ.get("AR_APAGADO_SIMULAR", "0") in ("1", "true", "yes"):
        log("SIMULACION: apagaria en %d min por: %s" % (margen_min, motivo))
        return 0

    log("APAGANDO en %d min: %s" % (margen_min, motivo))
    orden = ["/sbin/shutdown", "-h", "+%d" % margen_min,
             "Aula Remota se apaga: %s" % motivo]
    try:
        subprocess.run(orden, check=True, timeout=15)
    except (subprocess.SubprocessError, OSError) as e:
        log("Fallo al ejecutar shutdown: %s" % e)
        return 1
    return 0


def main():
    bandera = os.environ.get("AR_APAGADO_BANDERA",
                             "/etc/aula-remota/no-apagar")
    if os.path.exists(bandera):
        log("Desactivado: existe %s" % bandera)
        return 0

    if os.environ.get("AR_APAGADO_ACTIVO", "1") not in ("1", "true", "yes"):
        log("Desactivado por AR_APAGADO_ACTIVO")
        return 0

    estado = os.environ.get("AR_APAGADO_ESTADO",
                            "/var/lib/aula-remota/ultima-actividad")
    gracia_min = leer_int("AR_APAGADO_GRACIA_MIN", 15)
    inactividad_min = leer_int("AR_APAGADO_INACTIVIDAD_MIN", 40)
    margen_min = leer_int("AR_APAGADO_MARGEN_MIN", 2)
    hora_texto = os.environ.get("AR_APAGADO_HORA", "22:30")
    zona_texto = os.environ.get("AR_APAGADO_TZ", "America/Mexico_City")

    arriba_min = uptime_segundos() / 60.0

    # Periodo de gracia: recien encendida, nadie ha tenido tiempo de conectarse
    # todavia. Sin esto, la instancia que enciende la Lambda se apagaria antes
    # de que llegue el primer usuario.
    if arriba_min < gracia_min:
        log("Gracia: %.1f min encendida de %d. Sin decision." %
            (arriba_min, gracia_min))
        marca_actividad(estado)
        return 0

    # --- Mecanismo 1: hora fija -------------------------------------------
    #
    # LA ZONA HORARIA ES EXPLICITA A PROPOSITO. La instancia corre en UTC, asi
    # que comparar contra la hora del sistema apagaria a las 22:30 UTC, que en
    # Mexico son las 16:30: en plena clase. Se convierte a la zona configurada
    # antes de comparar.
    try:
        ahora = datetime.now(ZoneInfo(zona_texto))
    except Exception as e:
        log("Zona horaria '%s' invalida (%s). No se aplica el apagado por "
            "hora; el de inactividad sigue activo." % (zona_texto, e))
        ahora = None

    if ahora is not None:
        try:
            hh, mm = (int(x) for x in hora_texto.split(":", 1))
            limite = ahora.replace(hour=hh, minute=mm, second=0, microsecond=0)
        except (ValueError, TypeError):
            log("AR_APAGADO_HORA '%s' no tiene formato HH:MM" % hora_texto)
            limite = None

        if limite is not None and ahora >= limite:
            return apagar(margen_min, "hora programada %s (%s)" %
                          (hora_texto, zona_texto))

    # --- Mecanismo 2: inactividad -----------------------------------------
    activas = conexiones_activas(
        os.environ.get("AR_GUAC_INTERNA", "http://127.0.0.1:8080/guacamole"),
        os.environ.get("AR_GUAC_USUARIO", "supervisor"),
        os.environ.get("AR_GUAC_PASSWORD", ""))

    if activas is None:
        # Fallo seguro: sin dato fiable no se apaga por inactividad, y tampoco
        # se toca la marca, para que una caida larga de Guacamole no cuente
        # como actividad ni como inactividad.
        log("Actividad desconocida. No se apaga por inactividad.")
        return 0

    if activas > 0:
        marca_actividad(estado)
        log("%d conexion(es) activa(s). Contador reiniciado." % activas)
        return 0

    ultima = ultima_actividad(estado)
    if ultima is None:
        marca_actividad(estado)
        log("Sin conexiones activas y sin marca previa. Empieza la cuenta.")
        return 0

    quietos_min = (time.time() - ultima) / 60.0
    if quietos_min >= inactividad_min:
        return apagar(margen_min, "%d min sin sesiones" % int(quietos_min))

    log("Sin conexiones activas desde hace %.1f min (limite %d)." %
        (quietos_min, inactividad_min))
    return 0


if __name__ == "__main__":
    sys.exit(main())
