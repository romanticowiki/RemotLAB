#!/usr/bin/env python3
"""Pruebas unitarias del actualizador DDNS, sin tocar AWS ni Cloudflare."""

import importlib.util
import json
import unittest
from pathlib import Path


SCRIPT = (
    Path(__file__).resolve().parents[1]
    / "roles/dns_dinamico/files/actualizar_dns_cloudflare.py"
)


def cargar_modulo():
    spec = importlib.util.spec_from_file_location("actualizar_dns_cloudflare", SCRIPT)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


class Respuesta:
    def __init__(self, cuerpo, estado=200):
        self._cuerpo = cuerpo if isinstance(cuerpo, bytes) else cuerpo.encode()
        self.status = estado

    def read(self):
        return self._cuerpo

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False


class AbridorEnCola:
    def __init__(self, *respuestas):
        self.respuestas = list(respuestas)
        self.peticiones = []

    def __call__(self, peticion, timeout=0):
        self.peticiones.append((peticion, timeout))
        return self.respuestas.pop(0)


class DnsDinamicoTests(unittest.TestCase):
    def test_imdsv2_entrega_una_ipv4_publica(self):
        modulo = cargar_modulo()
        abrir = AbridorEnCola(
            Respuesta("token-imdsv2"),
            Respuesta("8.8.4.4\n"),
        )

        ip = modulo.obtener_ip_publica(
            abrir=abrir,
            intentos=1,
            dormir=lambda _segundos: None,
        )

        self.assertEqual(ip, "8.8.4.4")
        token_req, metadata_req = [p[0] for p in abrir.peticiones]
        self.assertEqual(token_req.get_method(), "PUT")
        self.assertIn("latest/api/token", token_req.full_url)
        self.assertEqual(
            metadata_req.headers["X-aws-ec2-metadata-token"], "token-imdsv2"
        )

    def test_rechaza_una_ip_que_no_es_publica(self):
        modulo = cargar_modulo()
        abrir = AbridorEnCola(Respuesta("token"), Respuesta("10.0.77.58"))

        with self.assertRaisesRegex(ValueError, "publica"):
            modulo.obtener_ip_publica(
                abrir=abrir,
                intentos=1,
                dormir=lambda _segundos: None,
            )

    def test_no_actualiza_si_cloudflare_ya_tiene_la_ip(self):
        modulo = cargar_modulo()
        abrir = AbridorEnCola(
            Respuesta(
                json.dumps(
                    {
                        "success": True,
                        "result": [
                            {
                                "id": "registro-1",
                                "type": "A",
                                "name": "lab.aulasremotas.net",
                                "content": "8.8.4.4",
                            }
                        ],
                    }
                )
            )
        )

        resultado = modulo.sincronizar_dns(
            "8.8.4.4",
            zone_id="zona-1",
            nombre="lab.aulasremotas.net",
            token="secreto-no-loguear",
            abrir=abrir,
            ttl=60,
        )

        self.assertEqual(resultado, "sin_cambios")
        self.assertEqual(len(abrir.peticiones), 1)
        self.assertEqual(abrir.peticiones[0][0].get_method(), "GET")

    def test_actualiza_el_registro_en_dns_only_con_ttl_corto(self):
        modulo = cargar_modulo()
        abrir = AbridorEnCola(
            Respuesta(
                json.dumps(
                    {
                        "success": True,
                        "result": [
                            {
                                "id": "registro-1",
                                "type": "A",
                                "name": "lab.aulasremotas.net",
                                "content": "1.1.1.1",
                            }
                        ],
                    }
                )
            ),
            Respuesta(json.dumps({"success": True, "result": {"id": "registro-1"}})),
        )

        resultado = modulo.sincronizar_dns(
            "8.8.4.4",
            zone_id="zona-1",
            nombre="lab.aulasremotas.net",
            token="secreto-no-loguear",
            abrir=abrir,
            ttl=60,
        )

        self.assertEqual(resultado, "actualizado")
        peticion = abrir.peticiones[1][0]
        self.assertEqual(peticion.get_method(), "PATCH")
        self.assertTrue(peticion.full_url.endswith("/registro-1"))
        self.assertEqual(peticion.headers["Authorization"], "Bearer secreto-no-loguear")
        cuerpo = json.loads(peticion.data)
        self.assertEqual(cuerpo["content"], "8.8.4.4")
        self.assertEqual(cuerpo["type"], "A")
        self.assertEqual(cuerpo["name"], "lab.aulasremotas.net")
        self.assertFalse(cuerpo["proxied"])
        self.assertEqual(cuerpo["ttl"], 60)

    def test_crea_el_registro_si_falta(self):
        modulo = cargar_modulo()
        abrir = AbridorEnCola(
            Respuesta(json.dumps({"success": True, "result": []})),
            Respuesta(json.dumps({"success": True, "result": {"id": "nuevo"}})),
        )

        resultado = modulo.sincronizar_dns(
            "8.8.4.4",
            zone_id="zona-1",
            nombre="lab.aulasremotas.net",
            token="secreto-no-loguear",
            abrir=abrir,
            ttl=60,
        )

        self.assertEqual(resultado, "creado")
        self.assertEqual(abrir.peticiones[1][0].get_method(), "POST")


if __name__ == "__main__":
    unittest.main()
