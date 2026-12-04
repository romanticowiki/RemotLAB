"""
Bloque A4: el Caddyfile tiene que reescribir X-Forwarded-For.

Toda la defensa de API-02 (limite de intentos de login por IP real) se apoya en
esa linea. Si alguien la borra, el fichero sigue siendo valido y el despliegue
funciona, pero un atacante puede cambiar la cabecera en cada peticion y el
limite deja de servir. Sin esta prueba, nada lo avisaria.
"""
import re
import unittest
from pathlib import Path

PLANTILLA = Path(__file__).resolve().parents[1] / "roles" / "caddy" / "templates" / "Caddyfile.j2"
LINEA = re.compile(r"^\s*header_up\s+X-Forwarded-For\s+\{http\.request\.remote\.host\}\s*$")


def sin_comentarios(texto):
    return [l for l in texto.splitlines() if not l.lstrip().startswith("#")]


class CaddyfileCabeceraTest(unittest.TestCase):
    def test_el_proxy_de_la_api_reescribe_x_forwarded_for_con_la_ip_que_ve_caddy(self):
        lineas = sin_comentarios(PLANTILLA.read_text(encoding="utf-8"))
        texto = "\n".join(lineas)
        bloque = re.search(r"handle\s+/api/\*\s*\{(.*?)\n    \}", texto, re.S)
        self.assertIsNotNone(bloque, "el Caddyfile ya no tiene 'handle /api/*'")
        self.assertTrue(
            any(LINEA.match(l) for l in bloque.group(1).splitlines()),
            "Falta 'header_up X-Forwarded-For {http.request.remote.host}' en el "
            "proxy de /api/*. Sin ella la API se fia de una cabecera que puede "
            "escribir el cliente: cambiandola en cada peticion se salta el "
            "limite de intentos de login por IP (API-02).")

    def test_un_comentario_no_cuenta_como_la_linea(self):
        """La propia prueba no se deja enganar por la linea comentada."""
        comentada = "handle /api/* {\n    reverse_proxy x {\n        # header_up X-Forwarded-For {http.request.remote.host}\n    }\n    }"
        self.assertFalse(any(LINEA.match(l) for l in sin_comentarios(comentada)))


if __name__ == "__main__":
    unittest.main()
