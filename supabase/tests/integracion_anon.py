# -*- coding: utf-8 -*-
"""Comprueba por HTTP si anon puede ejecutar las funciones publicas.

Se corre contra la base LOCAL de supabase start. Hace tres pasadas:

  1. Estado actual (con la migracion 08 aplicada): anon NO deberia poder.
  2. Se vuelve a conceder EXECUTE a anon a mano, reproduciendo el estado
     anterior a la 08: anon SI deberia poder, y eso demuestra que el agujero
     era real y no una suposicion.
  3. Se vuelve a revocar y se comprueba que queda cerrado otra vez.

No toca nada remoto. Uso:
    python probar-anon.py <url_api> <clave_anon> <contenedor_db>
"""
import json
import subprocess
import sys
import urllib.error
import urllib.request

FUNCIONES = ["tiene_permiso", "mi_sesion", "usuario_habilitado"]
CUERPOS = {"tiene_permiso": {"clave_permiso": "app.acceder"},
           "mi_sesion": {},
           "usuario_habilitado": {}}


def llamar(url_api, clave, funcion):
    """Devuelve el codigo HTTP de llamar a la funcion como anon."""
    url = url_api.rstrip("/") + "/rest/v1/rpc/" + funcion
    datos = json.dumps(CUERPOS.get(funcion, {})).encode()
    req = urllib.request.Request(url, data=datos, method="POST")
    req.add_header("apikey", clave)
    req.add_header("Authorization", "Bearer " + clave)
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, r.read(200).decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read(200).decode("utf-8", "replace")
    except Exception as e:
        return 0, str(e)[:120]


def sql(contenedor, texto):
    r = subprocess.run(
        ["docker", "exec", "-i", contenedor, "psql", "-U", "postgres",
         "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-q"],
        input=texto, capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("SQL fallo: " + (r.stderr or "")[:400])


FIRMAS = ["public.usuario_habilitado()", "public.tiene_rol(text)",
          "public.tiene_permiso(text)", "public.mi_sesion()",
          "public.registrar_evento(text, text, text, jsonb, text)"]


def pasada(titulo, url_api, clave, esperado):
    print("\n" + titulo)
    print("-" * len(titulo))
    bien = True
    for f in FUNCIONES:
        codigo, cuerpo = llamar(url_api, clave, f)
        ok = (codigo == 200) if esperado == "puede" else (codigo != 200)
        bien = bien and ok
        print("  %-22s HTTP %-4s %s   %s"
              % (f, codigo, "OK " if ok else "MAL", cuerpo.strip()[:60]))
    return bien


def main():
    url_api, clave, contenedor = sys.argv[1], sys.argv[2], sys.argv[3]

    r1 = pasada("1. Con la migracion 08 aplicada (anon NO debe poder)",
                url_api, clave, "no_puede")

    print("\n2. Reponiendo el estado anterior a la 08 (grant a anon)...")
    sql(contenedor, "\n".join(
        "grant execute on function %s to anon;" % f for f in FIRMAS))
    r2 = pasada("   Antes de la 08 (anon SI podia: el agujero)",
                url_api, clave, "puede")

    print("\n3. Revocando otra vez...")
    sql(contenedor, "\n".join(
        "revoke all on function %s from anon;" % f for f in FIRMAS))
    r3 = pasada("   Vuelve a estar cerrado",
                url_api, clave, "no_puede")

    print("\n" + "=" * 62)
    if r1 and r2 and r3:
        print("RESULTADO: el agujero era real y la migracion 08 lo cierra.")
        return 0
    print("RESULTADO: algo no cuadra, revisa las lineas marcadas MAL.")
    return 1


if __name__ == "__main__":
    sys.exit(main())
