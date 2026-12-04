# -*- coding: utf-8 -*-
"""Prueba de integracion REAL del modulo de autorizacion contra Supabase.

   COMO SE EJECUTA
     npx supabase start      (desde la carpeta supabase/)
     python -I supabase/tests/integracion_autorizacion.py

   Las claves que lleva dentro son las de la base LOCAL de supabase start:
   son identicas en todas las instalaciones, estan en la documentacion
   publica de Supabase y no abren nada remoto. No pongas aqui las del
   proyecto real.


Hasta ahora el modulo solo se habia probado contra dobles. Esto lo ejercita
contra un Supabase de verdad levantado en local (supabase start), que firma con
ES256 y expone JWKS igual que el proyecto de produccion.

Cubre los dos caminos que usa el sistema:
  - verificar_firma()  : lo que hace la API (verificacion local contra JWKS)
  - consultar_sesion() : lo que hace la Lambda (delega en Supabase por HTTP)
  - autorizar()        : los dos juntos, con permisos vivos

Crea dos cuentas de prueba, las usa y las borra al terminar.
No toca nada remoto.
"""
import base64
import json
import subprocess
import sys
import urllib.error
import urllib.request

import os
_AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(_AQUI, "..", "..", "aulaRemota", "lambda"))
import autorizacion_supabase as autz  # noqa: E402

API = "http://127.0.0.1:54321"
DB = "supabase_db_aula-remota"
SERVICIO = ("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1v"
            "Iiwicm9sZSI6InNlcnZpY2Vfcm9sZSIsImV4cCI6MTk4MzgxMjk5Nn0."
            "EGIM96RAZx35lJzdJsyH-qQwv8Hdp7fsn3W0YpN81IU")
ANON = ("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwi"
        "cm9sZSI6ImFub24iLCJleHAiOjE5ODM4MTI5OTZ9."
        "CRXP1A7WOeoJeXxjNni43kdQwgnWNReilDMblYTn_I0")

ADMIN_CORREO = "prueba.integracion.admin@uteq.edu.mx"
LLANO_CORREO = "prueba.integracion.llano@uteq.edu.mx"
CLAVE = "Contrasena-De-Prueba-Larga-9876"

fallos = []


def pedir(ruta, cuerpo, clave, metodo="POST"):
    req = urllib.request.Request(API + ruta, data=json.dumps(cuerpo).encode(),
                                 method=metodo)
    req.add_header("apikey", clave)
    req.add_header("Authorization", "Bearer " + clave)
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.status, json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode() or "{}")
        except Exception:
            return e.code, {}


def sql(texto):
    r = subprocess.run(
        ["docker", "exec", "-i", DB, "psql", "-U", "postgres", "-d", "postgres",
         "-v", "ON_ERROR_STOP=1", "-t", "-A"],
        input=texto, capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("SQL fallo:\n" + (r.stderr or "")[:600])
    return r.stdout.strip()


def comprobar(titulo, condicion, detalle=""):
    print("  %-62s %s" % (titulo, "OK" if condicion else "FALLO"))
    if not condicion:
        fallos.append(titulo + ("  <- " + detalle if detalle else ""))


def crear(correo):
    cod, cuerpo = pedir("/auth/v1/admin/users",
                        {"email": correo, "password": CLAVE,
                         "email_confirm": True}, SERVICIO)
    if cod not in (200, 201):
        raise SystemExit("no se pudo crear %s: %s %s" % (correo, cod, cuerpo))
    return cuerpo["id"]


def entrar(correo):
    cod, cuerpo = pedir("/auth/v1/token?grant_type=password",
                        {"email": correo, "password": CLAVE}, ANON)
    if cod != 200:
        raise SystemExit("no se pudo entrar como %s: %s %s" % (correo, cod, cuerpo))
    return cuerpo["access_token"]


def limpiar(ids):
    for i in ids:
        pedir("/auth/v1/admin/users/" + i, {}, SERVICIO, metodo="DELETE")


def main():
    print("Creando dos cuentas de prueba...")
    id_admin = crear(ADMIN_CORREO)
    id_llano = crear(LLANO_CORREO)
    try:
        print("Dandole el rol admin a una y dejando la otra sin rol...")
        sql("select administracion.asignar_rol('%s', 'admin');" % ADMIN_CORREO)
        sql("select administracion.habilitar_cuenta('%s', true);" % ADMIN_CORREO)
        sql("select administracion.habilitar_cuenta('%s', true);" % LLANO_CORREO)

        print("\nIniciando sesion de verdad (grant_type=password)...")
        tok_admin = entrar(ADMIN_CORREO)
        tok_llano = entrar(LLANO_CORREO)

        def trozo(t_, i):
            return json.loads(base64.urlsafe_b64decode(
                t_.split(".")[i] + "===").decode())
        cab = trozo(tok_admin, 0)
        emisor_real = trozo(tok_admin, 1).get("iss")
        print("  el JWT real viene firmado con %s, kid %s"
              % (cab.get("alg"), str(cab.get("kid"))[:8] + "..."))
        print("  emisor que declara el JWT: %s" % emisor_real)

        print("\n--- verificar_firma(): lo que hace la API, contra el JWKS real")
        datos = autz.verificar_firma(tok_admin, url_supabase=API,
                                     emisor=emisor_real)
        comprobar("firma ES256 valida contra el JWKS real", bool(datos.get("sub")))
        comprobar("el sub del JWT es el id de la cuenta", datos.get("sub") == id_admin,
                  "%s != %s" % (datos.get("sub"), id_admin))

        cab_b64, carga_b64, firma_b64 = tok_admin.split(".")
        carga = trozo(tok_admin, 1)
        carga["sub"] = "00000000-0000-0000-0000-000000000000"
        nueva = base64.urlsafe_b64encode(
            json.dumps(carga, separators=(",", ":")).encode()).rstrip(b"=").decode()
        manipulado = ".".join([cab_b64, nueva, firma_b64])
        try:
            autz.verificar_firma(manipulado, url_supabase=API, emisor=emisor_real)
            comprobar("JWT real con la carga cambiada: rechazado por firma", False)
        except autz.ErrorAutorizacion as e:
            comprobar("JWT real con la carga cambiada: rechazado por firma",
                      e.motivo == "firma", e.motivo)

        roto = tok_admin[:-4] + ("aaaa" if tok_admin[-4:] != "aaaa" else "bbbb")
        try:
            autz.verificar_firma(roto, url_supabase=API, emisor=emisor_real)
            comprobar("JWT con la firma corrompida: rechazado", False)
        except autz.ErrorAutorizacion as e:
            comprobar("JWT con la firma corrompida: rechazado",
                      e.motivo in ("firma", "formato"), e.motivo)

        try:
            autz.verificar_firma(tok_admin, url_supabase=API,
                                 emisor="https://otro.supabase.co/auth/v1")
            comprobar("JWT real con otro emisor esperado: rechazado", False)
        except autz.ErrorAutorizacion as e:
            comprobar("JWT real con otro emisor esperado: rechazado",
                      e.motivo == "emisor", e.motivo)

        print("\n--- consultar_sesion(): lo que hace la Lambda, contra mi_sesion real")
        ses = autz.consultar_sesion(tok_admin, url_supabase=API,
                                    clave_publicable=ANON)
        comprobar("mi_sesion() real devuelve la identidad",
                  ses.get("correo") == ADMIN_CORREO, str(ses)[:120])
        comprobar("la cuenta sale habilitada", ses.get("habilitado") is True)
        comprobar("el rol real es admin", "admin" in (ses.get("roles") or []),
                  str(ses.get("roles")))
        comprobar("llegan los 12 permisos", len(ses.get("permisos") or []) == 12,
                  "son %d" % len(ses.get("permisos") or []))

        print("\n--- autorizar(): los dos caminos, con permisos vivos")
        s = autz.autorizar(tok_admin, "infraestructura.encender", url_supabase=API,
                           clave_publicable=ANON, verificar_local=True)
        comprobar("admin + verificacion local: autorizado (camino de la API)",
                  s.get("correo") == ADMIN_CORREO)

        s = autz.autorizar(tok_admin, "infraestructura.encender", url_supabase=API,
                           clave_publicable=ANON, verificar_local=False)
        comprobar("admin sin verificacion local: autorizado (camino de la Lambda)",
                  s.get("correo") == ADMIN_CORREO)

        try:
            autz.autorizar(tok_llano, "infraestructura.encender", url_supabase=API,
                           clave_publicable=ANON, verificar_local=False)
            comprobar("cuenta sin rol: rechazada", False)
        except autz.ErrorAutorizacion as e:
            comprobar("cuenta sin rol: rechazada", e.codigo_http == 403, e.motivo)
            comprobar("el rechazo lleva la identidad para auditar",
                      bool(getattr(e, "sesion", None)), "sesion=None")

        print("\n--- revocacion en vivo: se le quita el permiso y deja de poder")
        sql("select administracion.revocar_permiso_de_rol('admin', "
            "'infraestructura.encender');")
        try:
            autz.autorizar(tok_admin, "infraestructura.encender", url_supabase=API,
                           clave_publicable=ANON, verificar_local=False)
            comprobar("permiso revocado: el MISMO JWT deja de servir", False)
        except autz.ErrorAutorizacion as e:
            comprobar("permiso revocado: el MISMO JWT deja de servir",
                      e.motivo == "sin_permiso", e.motivo)
        sql("select administracion.conceder_permiso_a_rol('admin', "
            "'infraestructura.encender');")

        print("\n--- cuenta deshabilitada con el JWT aun vigente")
        sql("select administracion.habilitar_cuenta('%s', false);" % ADMIN_CORREO)
        try:
            autz.autorizar(tok_admin, "infraestructura.encender", url_supabase=API,
                           clave_publicable=ANON, verificar_local=False)
            comprobar("cuenta deshabilitada: rechazada aunque el JWT valga", False)
        except autz.ErrorAutorizacion as e:
            comprobar("cuenta deshabilitada: rechazada aunque el JWT valga",
                      e.codigo_http == 403, e.motivo)
    finally:
        print("\nBorrando las cuentas de prueba...")
        limpiar([id_admin, id_llano])
        queda = sql("select count(*) from auth.users where email like "
                    "'prueba.integracion.%';")
        print("  cuentas de prueba que quedan: %s" % queda)

    print("\n" + "=" * 66)
    if fallos:
        print("FALLOS (%d):" % len(fallos))
        for f in fallos:
            print("  - " + f)
        return 1
    print("TODO OK: el modulo funciona contra un Supabase real, no contra dobles.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
