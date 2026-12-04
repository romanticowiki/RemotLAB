#!/usr/bin/env python3
"""Valida el RBAC generado para Guacamole sin tocar una base real."""

from pathlib import Path

import jinja2
import yaml


ROOT = Path(__file__).resolve().parents[1]


def main():
    variables = yaml.safe_load(
        (ROOT / "inventory/group_vars/lab/main.yml").read_text(encoding="utf-8")
    )
    usuarios = variables["usuarios_lab"]
    variables["pw_linux"] = {u["nombre"]: "CLAVE_LINUX_PRUEBA" for u in usuarios}
    variables["pw_vnc"] = {u["nombre"]: "VNC_TEST" for u in usuarios}

    entorno = jinja2.Environment(
        loader=jinja2.FileSystemLoader(
            str(ROOT / "roles/docker_stack/templates")
        ),
        undefined=jinja2.StrictUndefined,
        keep_trailing_newline=True,
    )
    sql = entorno.get_template("02-conexiones.sql.j2").render(**variables)

    for rol in ("administrador", "maestro", "alumno"):
        assert f"VALUES ('{rol}', 'USER_GROUP');" in sql

    for usuario in usuarios:
        nombre = usuario["nombre"]
        assert f"VALUES ('{nombre}', 'USER');" in sql
        assert f"WHERE name = '{nombre}' AND type = 'USER';" in sql
        assert f"grupo.name = '{usuario['rol']}'" in sql

    alumnos = [u for u in usuarios if u["rol"] == "alumno"]
    assert sql.count("'read-only', 'true'") == len(alumnos)
    for alumno in alumnos:
        assert f"Observacion - {alumno['conexion']}" in sql

    assert sql.count("INSERT INTO guacamole_connection (") == len(usuarios) + len(
        alumnos
    )
    assert "CONCAT('CLAVE_LINUX_PRUEBA', HEX(@salt_usuario_" in sql
    assert "name = 'administrador' AND type = 'USER_GROUP'" in sql
    assert "name = 'maestro' AND type = 'USER_GROUP'" in sql

    # El grupo alumno no recibe READ global: cada alumno obtiene un permiso
    # directo y por eso no puede descubrir escritorios de otros alumnos.
    assert "name = 'alumno' AND type = 'USER_GROUP';\n{%" not in sql

    print("OK: usuarios, grupos y conexiones de observacion RBAC")


if __name__ == "__main__":
    main()
