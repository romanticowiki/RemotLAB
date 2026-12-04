#!/usr/bin/env python3
"""Mantiene el registro A del laboratorio alineado con la IPv4 de EC2.

No usa servicios externos para descubrir la direccion: consulta IMDSv2, que
solo es accesible desde la propia instancia. El token de Cloudflare llega por
un EnvironmentFile de systemd y nunca se escribe en logs.
"""

import ipaddress
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request


IMDS_TOKEN_URL = "http://169.254.169.254/latest/api/token"
IMDS_PUBLIC_IPV4_URL = "http://169.254.169.254/latest/meta-data/public-ipv4"
CLOUDFLARE = "https://api.cloudflare.com/client/v4"


def _leer(respuesta):
    bruto = respuesta.read().decode("utf-8")
    try:
        datos = json.loads(bruto)
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise RuntimeError("La API devolvio una respuesta no valida") from exc
    if not isinstance(datos, dict) or datos.get("success") is not True:
        raise RuntimeError("Cloudflare rechazo la operacion DNS")
    return datos


def obtener_ip_publica(
    *, abrir=urllib.request.urlopen, intentos=12, dormir=time.sleep
):
    """Obtiene y valida la IPv4 publica mediante IMDSv2, con reintentos."""
    ultimo_error = None
    for intento in range(intentos):
        try:
            peticion_token = urllib.request.Request(
                IMDS_TOKEN_URL,
                data=b"",
                method="PUT",
                headers={
                    "X-aws-ec2-metadata-token-ttl-seconds": "300",
                },
            )
            with abrir(peticion_token, timeout=3) as respuesta:
                token_imds = respuesta.read().decode("utf-8").strip()
            if not token_imds:
                raise ValueError("IMDSv2 no entrego token")

            peticion_ip = urllib.request.Request(
                IMDS_PUBLIC_IPV4_URL,
                headers={"X-aws-ec2-metadata-token": token_imds},
            )
            with abrir(peticion_ip, timeout=3) as respuesta:
                ip_actual = respuesta.read().decode("ascii").strip()

            direccion = ipaddress.ip_address(ip_actual)
            if direccion.version != 4 or not direccion.is_global:
                raise ValueError("IMDSv2 no devolvio una IPv4 publica")
            return str(direccion)
        except (
            OSError,
            UnicodeError,
            ValueError,
            urllib.error.HTTPError,
            urllib.error.URLError,
        ) as exc:
            ultimo_error = exc
            if intento + 1 < intentos:
                dormir(5)

    raise ValueError("No se pudo obtener una IPv4 publica desde IMDSv2") from ultimo_error


def _peticion_cloudflare(metodo, url, token, *, cuerpo=None):
    datos = None if cuerpo is None else json.dumps(cuerpo).encode("utf-8")
    return urllib.request.Request(
        url,
        data=datos,
        method=metodo,
        headers={
            "Accept": "application/json",
            "Authorization": f"Bearer {token}",
            **({"Content-Type": "application/json"} if datos is not None else {}),
        },
    )


def sincronizar_dns(
    ip_actual,
    *,
    zone_id,
    nombre,
    token,
    abrir=urllib.request.urlopen,
    ttl=60,
):
    """Crea o corrige un unico registro A DNS-only de forma idempotente."""
    direccion = ipaddress.ip_address(ip_actual)
    if direccion.version != 4 or not direccion.is_global:
        raise ValueError("La direccion a publicar no es una IPv4 publica")
    if not token:
        raise ValueError("Falta el token de Cloudflare")
    if not zone_id or not nombre:
        raise ValueError("Faltan la zona o el nombre DNS")

    consulta = urllib.parse.urlencode({"type": "A", "name": nombre})
    base = f"{CLOUDFLARE}/zones/{zone_id}/dns_records"
    listar = _peticion_cloudflare("GET", f"{base}?{consulta}", token)
    with abrir(listar, timeout=10) as respuesta:
        registros = _leer(respuesta).get("result", [])

    exactos = [
        registro
        for registro in registros
        if registro.get("type") == "A" and registro.get("name") == nombre
    ]
    if len(exactos) > 1:
        raise RuntimeError("Hay mas de un registro A con el nombre configurado")

    cuerpo = {
        "type": "A",
        "name": nombre,
        "content": str(direccion),
        "proxied": False,
        "ttl": int(ttl),
    }

    if exactos:
        registro = exactos[0]
        contenido_actual = registro.get("content")
        dns_only = registro.get("proxied", False) is False
        ttl_actual = int(registro.get("ttl", ttl))
        if contenido_actual == str(direccion) and dns_only and ttl_actual == int(ttl):
            return "sin_cambios"

        actualizar = _peticion_cloudflare(
            "PATCH", f"{base}/{registro['id']}", token, cuerpo=cuerpo
        )
        with abrir(actualizar, timeout=10) as respuesta:
            _leer(respuesta)
        return "actualizado"

    crear = _peticion_cloudflare("POST", base, token, cuerpo=cuerpo)
    with abrir(crear, timeout=10) as respuesta:
        _leer(respuesta)
    return "creado"


def main():
    ip_actual = obtener_ip_publica()
    resultado = sincronizar_dns(
        ip_actual,
        zone_id=os.environ.get("CLOUDFLARE_ZONE_ID", ""),
        nombre=os.environ.get("CLOUDFLARE_RECORD_NAME", ""),
        token=os.environ.get("CLOUDFLARE_API_TOKEN", ""),
        ttl=int(os.environ.get("CLOUDFLARE_TTL", "60")),
    )
    print(f"DNS Cloudflare: {resultado}; {ip_actual}")


if __name__ == "__main__":
    main()
