"""Contrato del bloque "apagado" de /api/v1/estado."""

import importlib.util
import json
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[1]
API_PATH = ROOT / "roles" / "api" / "files" / "api.py"
MEXICO = ZoneInfo("America/Mexico_City")


def cargar_api():
    spec = importlib.util.spec_from_file_location("aula_remota_api_apagado", API_PATH)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


class ApagadoTest(unittest.TestCase):
    def setUp(self):
        self.api = cargar_api()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.config = self.dir / "apagado.json"
        self.bandera = self.dir / "no-apagar"
        self.api.APAGADO_CONFIG = str(self.config)

    def escribir(self, **cambios):
        cfg = {"activo": True, "hora": "22:30", "tz": "America/Mexico_City",
               "inactividad_min": 40, "gracia_min": 15,
               "bandera": str(self.bandera)}
        cfg.update(cambios)
        self.config.write_text(json.dumps(cfg), encoding="utf-8")

    def test_la_hora_es_de_mexico_aunque_el_sistema_este_en_utc(self):
        self.escribir()
        # 20:30 UTC = 14:30 en Mexico: quedan 8 h para las 22:30 locales.
        ahora = datetime(2026, 12, 4, 20, 30, tzinfo=timezone.utc)

        r = self.api.apagado(ahora)

        self.assertEqual(r["faltan_seg"], 8 * 3600)
        self.assertEqual(
            datetime.fromtimestamp(r["proximo"], MEXICO),
            datetime(2026, 12, 4, 22, 30, tzinfo=MEXICO))
        self.assertEqual((r["hora"], r["inactividad_min"], r["activo"]),
                         ("22:30", 40, True))

    def test_no_confunde_22_30_utc_con_22_30_de_mexico(self):
        self.escribir()
        # 22:30 UTC son las 16:30 en Mexico: todavia faltan 6 h.
        ahora = datetime(2026, 12, 4, 22, 30, tzinfo=timezone.utc)
        self.assertEqual(self.api.apagado(ahora)["faltan_seg"], 6 * 3600)

    def test_si_la_hora_de_hoy_ya_paso_el_proximo_es_manana(self):
        self.escribir()
        # 23:00 en Mexico del 4 = 05:00 UTC del 5.
        ahora = datetime(2026, 12, 5, 5, 0, tzinfo=timezone.utc)

        r = self.api.apagado(ahora)

        self.assertEqual(r["faltan_seg"], 23 * 3600 + 30 * 60)
        self.assertEqual(
            datetime.fromtimestamp(r["proximo"], MEXICO),
            datetime(2026, 12, 5, 22, 30, tzinfo=MEXICO))

    def test_en_el_instante_exacto_ya_cuenta_como_pasada(self):
        self.escribir()
        ahora = datetime(2026, 12, 4, 22, 30, tzinfo=MEXICO)
        self.assertEqual(self.api.apagado(ahora)["faltan_seg"], 24 * 3600)

    def test_fichero_ausente_devuelve_vacio(self):
        self.assertEqual(self.api.apagado(), {})

    def test_fichero_corrupto_o_con_valores_imposibles_devuelve_vacio(self):
        self.config.write_text("{esto no es json", encoding="utf-8")
        self.assertEqual(self.api.apagado(), {})
        self.config.write_text("[1, 2]", encoding="utf-8")
        self.assertEqual(self.api.apagado(), {})
        for malo in ({"hora": "25:99"}, {"hora": None}, {"tz": "Marte/Olimpo"},
                     {"inactividad_min": "40"}, {"inactividad_min": 0}):
            self.escribir(**malo)
            self.assertEqual(self.api.apagado(), {}, malo)

    def test_la_bandera_desactiva_el_apagado(self):
        self.escribir()
        self.bandera.write_text("", encoding="utf-8")

        r = self.api.apagado()

        self.assertIs(r["activo"], False)
        self.assertEqual(r["motivo_inactivo"], "bandera")

    def test_activo_falso_en_la_configuracion_desactiva_el_apagado(self):
        self.escribir(activo=False)

        r = self.api.apagado()

        self.assertIs(r["activo"], False)
        self.assertEqual(r["motivo_inactivo"], "configuracion")

    def test_estado_completo_sobrevive_a_un_apagado_roto(self):
        self.config.write_text("basura", encoding="utf-8")
        for nombre in ("recursos", "servicios", "sesiones"):
            setattr(self.api, nombre, lambda *a, **k: [] if nombre != "recursos" else {})
        self.api.alertas = lambda *a, **k: []
        self.api.avisos_pendientes = lambda c, ahora=None: c  # sin tocar el disco real

        self.assertEqual(self.api.estado_completo()["apagado"], {})


if __name__ == "__main__":
    unittest.main()
