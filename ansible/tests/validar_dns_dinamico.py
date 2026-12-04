#!/usr/bin/env python3
"""Contrato RED para DNS dinamico de ``lab.aulasremotas.net``.

La prueba es deliberadamente estatica: valida que la automatizacion pueda
reconstruirse con Ansible sin contactar AWS ni Cloudflare desde CI.
"""

import ast
import re
from pathlib import Path

import yaml


ANSIBLE = Path(__file__).resolve().parents[1]
REPO = ANSIBLE.parent
ROLE = ANSIBLE / "roles/dns_dinamico"


def cargar_yaml(ruta):
    return yaml.safe_load(ruta.read_text(encoding="utf-8"))


def tareas_aplanadas(tareas):
    for tarea in tareas:
        yield tarea
        for bloque in ("block", "rescue", "always"):
            yield from tareas_aplanadas(tarea.get(bloque, []))


def validar_sin_elastic_ip():
    """La IP publica debe ser efimera y asignada por la subred/instancia."""
    terraform = "\n".join(
        ruta.read_text(encoding="utf-8") for ruta in REPO.glob("*.tf")
    )
    assert not re.search(r'resource\s+"aws_eip"', terraform)
    assert not re.search(r'resource\s+"aws_eip_association"', terraform)
    assert "associate_public_ip_address = true" in terraform
    assert "map_public_ip_on_launch = true" in terraform


def validar_rol_ansible():
    """El actualizador debe instalarse con Ansible y quedar activo al arrancar."""
    roles = cargar_yaml(ANSIBLE / "site.yml")[0]["roles"]
    dns = next(rol for rol in roles if rol.get("role") == "dns_dinamico")
    assert "dns" in dns["tags"]

    rutas = {
        "script": ROLE / "files/actualizar_dns_cloudflare.py",
        "tareas": ROLE / "tasks/main.yml",
        "servicio": ROLE / "templates/aula-remota-dns.service.j2",
        "timer": ROLE / "templates/aula-remota-dns.timer.j2",
        "entorno": ROLE / "templates/dns-cloudflare.env.j2",
    }
    for nombre, ruta in rutas.items():
        assert ruta.is_file(), f"Falta {nombre}: {ruta.relative_to(REPO)}"

    tareas = list(tareas_aplanadas(cargar_yaml(rutas["tareas"])))
    secretos = [
        t
        for t in tareas
        if t.get("ansible.builtin.template", {}).get("src")
        == "dns-cloudflare.env.j2"
    ]
    assert len(secretos) == 1
    assert str(secretos[0]["ansible.builtin.template"]["mode"]) == "0600"
    assert secretos[0].get("no_log") is True

    timers = [
        t.get("ansible.builtin.systemd_service", {})
        for t in tareas
        if t.get("ansible.builtin.systemd_service", {}).get("name")
        == "aula-remota-dns.timer"
    ]
    assert any(t.get("enabled") is True and t.get("state") == "started" for t in timers)


def validar_unidades_systemd():
    servicio = (ROLE / "templates/aula-remota-dns.service.j2").read_text(
        encoding="utf-8"
    )
    timer = (ROLE / "templates/aula-remota-dns.timer.j2").read_text(
        encoding="utf-8"
    )

    assert "After=network-online.target" in servicio
    assert "Wants=network-online.target" in servicio
    assert "EnvironmentFile=" in servicio
    assert "actualizar_dns_cloudflare.py" in servicio
    assert "NoNewPrivileges=true" in servicio
    assert "PrivateTmp=true" in servicio
    assert "OnBootSec=" in timer
    assert "OnUnitActiveSec=" in timer
    assert "Persistent=true" in timer


def validar_script():
    ruta = ROLE / "files/actualizar_dns_cloudflare.py"
    fuente = ruta.read_text(encoding="utf-8")
    ast.parse(fuente)

    # IMDSv2 evita depender de un servicio externo para descubrir la IP y no
    # permite una consulta de metadata sin token.
    assert "latest/api/token" in fuente
    assert "X-aws-ec2-metadata-token-ttl-seconds" in fuente
    assert "latest/meta-data/public-ipv4" in fuente
    assert "X-aws-ec2-metadata-token" in fuente

    # El token de Cloudflare se transmite como Bearer, nunca como query string.
    assert "api.cloudflare.com/client/v4" in fuente
    assert "Authorization" in fuente and "Bearer" in fuente
    assert "ipaddress.ip_address" in fuente
    assert ".is_global" in fuente

    # Debe ser idempotente y conservar DNS only y TTL al mutar el registro.
    assert re.search(r"contenido_actual|ip_actual|record.*content", fuente, re.I)
    assert re.search(r"proxied.{0,40}false", fuente, re.I | re.S)
    assert "ttl" in fuente.lower()
    assert re.search(r'("PATCH"|"PUT")', fuente)

    # Nunca incrustar un secreto real ni imprimir el valor recibido.
    assert not re.search(r"print\s*\([^\n]*(token|authorization)", fuente, re.I)


def validar_secreto_de_ejemplo():
    ejemplo = cargar_yaml(ANSIBLE / "inventory/group_vars/lab/secrets.example.yml")
    assert "cloudflare_api_token" in ejemplo
    valor = str(ejemplo["cloudflare_api_token"])
    assert valor and "REEMPLAZ" in valor.upper()


if __name__ == "__main__":
    validar_sin_elastic_ip()
    validar_rol_ansible()
    validar_unidades_systemd()
    validar_script()
    validar_secreto_de_ejemplo()
    print("OK: IP efimera y DNS de Cloudflare se autocorrigen sin exponer secretos")
