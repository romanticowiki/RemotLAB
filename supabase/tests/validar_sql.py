#!/usr/bin/env python3
"""Validador mecanico del SQL de supabase/ (sin base de datos).

Comprueba, sobre migrations/*.sql, tests/*.sql y consolidado.sql:
  1. todo ASCII;
  2. comillas simples y dobles balanceadas (con '' como escape);
  3. bloques de dolar ($$ o $etiqueta$) emparejados;
  4. parentesis balanceados, tambien dentro de cada cuerpo de dolar;
  5. consolidado.sql es exactamente la concatenacion de las migraciones, en
     orden de nombre de fichero y con el formato de scripts/generar-consolidado.ps1
     (se comparan los saltos de linea normalizados, porque el .ps1 mezcla LF
     de la cabecera con CRLF de AppendLine en Windows).

No sustituye a ejecutar el SQL en PostgreSQL: solo caza errores de forma.
Uso:  python supabase/tests/validar_sql.py        (codigo de salida 0 = todo bien)
"""
import re
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
ETIQUETA = re.compile(r"\$[A-Za-z_][A-Za-z_0-9]*\$|\$\$")


def escanear(t, base_linea=1):
    """Devuelve lista de errores de un trozo de SQL, recursivo en cuerpos $$."""
    errores = []
    i, n, linea = 0, len(t), base_linea
    pila = []  # (caracter, linea)
    while i < n:
        c = t[i]
        if c == "\n":
            linea += 1
            i += 1
        elif t.startswith("--", i):
            j = t.find("\n", i)
            i = n if j < 0 else j
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2)
            if j < 0:
                errores.append(f"linea {linea}: comentario /* sin cerrar")
                return errores
            linea += t.count("\n", i, j)
            i = j + 2
        elif c == "'" or c == '"':
            j, ini = i + 1, linea
            while True:
                if j >= n:
                    errores.append(f"linea {ini}: comilla {c} sin cerrar")
                    return errores
                if t[j] == c:
                    if j + 1 < n and t[j + 1] == c:  # escape ''
                        j += 2
                        continue
                    break
                if t[j] == "\n":
                    linea += 1
                j += 1
            i = j + 1
        elif c == "$":
            m = ETIQUETA.match(t, i)
            if not m:
                i += 1
                continue
            tag = m.group(0)
            j = t.find(tag, m.end())
            if j < 0:
                errores.append(f"linea {linea}: bloque {tag} sin cerrar")
                return errores
            cuerpo = t[m.end():j]
            errores += escanear(cuerpo, linea)
            linea += t.count("\n", i, j)
            i = j + len(tag)
        elif c in "([":
            pila.append((c, linea))
            i += 1
        elif c in ")]":
            if not pila or pila[-1][0] != ("(" if c == ")" else "["):
                errores.append(f"linea {linea}: '{c}' sin pareja")
                return errores
            pila.pop()
            i += 1
        else:
            i += 1
    for c, ln in pila:
        errores.append(f"linea {ln}: '{c}' sin cerrar")
    return errores


def norm(b):
    return b.replace("\r\n", "\n")


def esperado_consolidado(migs):
    ps1 = (RAIZ / "scripts" / "generar-consolidado.ps1").read_text(encoding="utf-8")
    m = re.search(r"\$cabecera = @'\r?\n(.*?)\r?\n'@", ps1, re.S)
    if not m:
        raise SystemExit("no se encontro la cabecera en generar-consolidado.ps1")
    cab = norm(m.group(1))
    out = cab + "\n"
    for f in migs:
        out += "\n"
        out += "-- " + "#" * 77 + "\n"
        out += f"-- ## {f.name}\n"
        out += "-- " + "#" * 77 + "\n"
        out += "\n"
        out += norm(f.read_text(encoding="utf-8")) + "\n"
    out += "\ncommit;\n\n"
    return out


def main():
    fallos = 0
    migs = sorted((RAIZ / "migrations").glob("*.sql"), key=lambda p: p.name)
    ficheros = migs + sorted((RAIZ / "tests").glob("*.sql")) + [RAIZ / "consolidado.sql"]
    for f in ficheros:
        datos = f.read_bytes()
        errs = []
        malos = [i for i, b in enumerate(datos) if b > 127]
        if malos:
            ln = datos[: malos[0]].count(b"\n") + 1
            errs.append(f"{len(malos)} bytes no ASCII, el primero en la linea {ln}")
        errs += escanear(datos.decode("ascii", "replace"))
        rel = f.relative_to(RAIZ)
        print(f"{'FALLO' if errs else 'OK   '} {rel}  ({len(datos.splitlines())} lineas)")
        for e in errs:
            print("        " + e)
        fallos += bool(errs)

    esp = esperado_consolidado(migs)
    real = norm((RAIZ / "consolidado.sql").read_text(encoding="utf-8"))
    if esp == real:
        print(f"OK    consolidado.sql == concatenacion exacta de {len(migs)} migraciones")
    else:
        fallos += 1
        for k, (a, b) in enumerate(zip(esp.splitlines(), real.splitlines()), 1):
            if a != b:
                print(f"FALLO consolidado.sql difiere de las migraciones en la linea {k}")
                print(f"        esperado: {a[:90]!r}\n        real:     {b[:90]!r}")
                break
        else:
            print(f"FALLO consolidado.sql: longitud distinta ({len(real.splitlines())} vs {len(esp.splitlines())} lineas)")
    for f in migs:
        if f.name not in real:
            fallos += 1
            print(f"FALLO consolidado.sql no menciona {f.name}")

    print("\nRESULTADO:", "CORRECTO" if not fallos else f"{fallos} FALLO(S)")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main())
