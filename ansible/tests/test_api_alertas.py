"""Contrato del campo "estado" de las alertas de /api/v1/estado."""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
API_PATH = ROOT / "roles" / "api" / "files" / "api.py"


def cargar_api():
    spec = importlib.util.spec_from_file_location("aula_remota_api_alertas", API_PATH)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


SANO = {
    "memoria": {"por_ciento": 40},
    "cpu": {"por_ciento": 10},
    "disco": {"por_ciento": 30},
}


class AlertasEstadoTest(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()

    def test_con_problemas_cada_alerta_es_abierta(self):
        res = {**SANO, "memoria": {"por_ciento": 95}}
        svc = [{"nombre": "MariaDB", "estado": "crit", "estado_texto": "Caido"}]
        ses = {"limite": 10, "activas": 10}
        ale = self.api.alertas(res, svc, ses)
        self.assertGreaterEqual(len(ale), 3)
        for a in ale:
            self.assertEqual(a["estado"], "abierta")
            self.assertNotEqual(a["tono"], "ok")

    def test_sin_problemas_todo_bien_no_es_un_aviso_pendiente(self):
        ale = self.api.alertas(SANO, [], {"limite": 10, "activas": 2})
        self.assertEqual(len(ale), 1)
        self.assertEqual(ale[0]["tono"], "ok")
        self.assertEqual(ale[0]["que"], "Todo funciona bien")
        self.assertEqual(ale[0]["estado"], "informativa")
        self.assertEqual([a for a in ale if a["estado"] == "abierta"], [])


if __name__ == "__main__":
    unittest.main()
