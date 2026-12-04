#!/usr/bin/env python3
"""Regresion: un escritorio congelado debe poder descongelarse sin sesion."""

import importlib.util
import os
from pathlib import Path
from types import SimpleNamespace

import jinja2


ROOT = Path(__file__).resolve().parents[1]


def cargar_api():
    ruta = ROOT / "roles/api/files/api.py"
    anterior = os.environ.get("AR_CONEXIONES_USUARIO")
    os.environ["AR_CONEXIONES_USUARIO"] = (
        "PC-Alumno-1=alumno1,PC-Maestro-1=maestro1"
    )
    try:
        spec = importlib.util.spec_from_file_location(
            "aula_remota_api_prueba_congelacion", ruta
        )
        modulo = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(modulo)
        return modulo
    finally:
        if anterior is None:
            os.environ.pop("AR_CONEXIONES_USUARIO", None)
        else:
            os.environ["AR_CONEXIONES_USUARIO"] = anterior


def validar_estado_congelado_sin_sesion():
    api = cargar_api()
    # sesiones() hace dos consultas: conexiones y cuentas bloqueadas.
    api.sql = lambda consulta, timeout=12: (
        [["0", ""]] if "u.disabled = 1" in consulta
        else [["PC-Alumno-1", "5902", "1", "0", "NULL", "NULL", "NULL"]]
    )
    api.puerto_escucha = lambda _puerto, _host: True
    api.obtener_ip_privada = lambda: "10.0.77.58"
    # Un solo "systemctl show -p Id -p FreezerState <unidades>" para todos los
    # escritorios: una seccion "Clave=valor" por unidad.
    api.subprocess.run = lambda *_args, **_kwargs: SimpleNamespace(
        returncode=0,
        stdout="Id=vncserver-alumno1.service\nFreezerState=frozen\n",
        stderr="",
    )

    conexion = api.sesiones()["conexiones"][0]

    assert conexion["activa"] is False
    assert conexion["usuario"] is None
    assert conexion["propietario"] == "alumno1"
    assert conexion["congelado"] is True
    assert conexion["bloqueada"] is False


def valores_por_defecto_del_rol():
    """
    Los defaults del rol, leidos del fichero.

    Antes esta funcion no existia y las variables se escribian a mano aqui.
    Cada vez que el rol estrenaba una (las de Supabase, por ejemplo) este
    validador se rompia con UndefinedError y nadie se enteraba, porque no
    forma parte de la suite de unittest. Leyendolas del fichero ya no se
    separan.
    """
    try:
        import yaml
    except ImportError:
        return {}
    ruta = ROOT / "roles/api/defaults/main.yml"
    with ruta.open(encoding="utf-8") as f:
        return yaml.safe_load(f) or {}


def validar_mapeo_en_entorno_ansible():
    entorno = jinja2.Environment(
        loader=jinja2.FileSystemLoader(str(ROOT / "roles/api/templates")),
        undefined=jinja2.StrictUndefined,
    )
    variables = dict(valores_por_defecto_del_rol())
    variables.update(
        api_host="0.0.0.0",
        api_puerto=8000,
        api_token="TOKEN_PRUEBA",
        usuarios_lab=[
            {"nombre": "alumno1", "conexion": "PC-Alumno-1"},
            {"nombre": "maestro1", "conexion": "PC-Maestro-1"},
        ],
        mysql_database="guacamole_db",
        guac_url_interna="http://127.0.0.1:8080/guacamole",
        guac_puerto_publico=8080,
        lab_fqdn="lab.aulasremotas.net",
        proxy_activo="caddy",
        guac_usuario_app="supervisor",
        guac_supervisor_password="CLAVE_PRUEBA",
        api_eventos_ruta="/var/log/aula-remota/eventos.jsonl",
        api_avisos_ruta="/var/lib/aula-remota/avisos.db",
        guacamole_sufijo_observar=" (observar)",
    )
    render = entorno.get_template("api.env.j2").render(**variables)
    linea = next(
        (l for l in render.splitlines() if l.startswith("AR_CONEXIONES_USUARIO=")),
        "",
    )
    assert linea == (
        "AR_CONEXIONES_USUARIO="
        "PC-Alumno-1=alumno1,PC-Maestro-1=maestro1"
    )


if __name__ == "__main__":
    validar_estado_congelado_sin_sesion()
    validar_mapeo_en_entorno_ansible()
    print("OK: propietario y congelacion sobreviven al cierre de Guacamole")
