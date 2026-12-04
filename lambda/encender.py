"""
Encendido bajo demanda de la instancia de Aula Remota.

Se invoca desde la aplicacion movil por una Function URL. Es la contraparte del
apagado automatico que corre dentro de la instancia (rol de Ansible "apagado"):
la instancia se apaga sola a las 22:30 o tras 40 minutos sin sesiones, y esto es
lo que permite volver a encenderla sin entrar a la consola de AWS.

POR QUE UNA LAMBDA Y NO LLAMAR A LA API DE AWS DESDE EL TELEFONO
----------------------------------------------------------------
Porque las credenciales de AWS no pueden vivir en la aplicacion. El requerimiento
lo dice sin matices: "Las claves de AWS no deberan almacenarse en la aplicacion
movil bajo ninguna circunstancia". La Lambda las obtiene de su rol de ejecucion,
que solo puede consultar y controlar una unica instancia, y el telefono solo
conoce un token.

AUTENTICACION Y AUTORIZACION
----------------------------
La Function URL va con AuthType NONE porque firmar con SigV4 exigiria
credenciales de AWS en el telefono, que es justo lo que se quiere evitar. La
puerta es el JWT de Supabase Auth de la persona, en "Authorization: Bearer".
El token estatico compartido (X-Auth-Token, AR_TOKEN) ya no existe.

La Lambda NO verifica la firma en local (ARQUITECTURA-SUPABASE.md, seccion 6):
ES256 necesita "cryptography", que es binario, y el zip es de la biblioteca
estandar. En su lugar llama a rpc/mi_sesion con el JWT de la persona: PostgREST
valida la firma y devuelve perfil, habilitado y permisos DE AHORA, de modo que
revocar a alguien surte efecto de inmediato. Cada accion exige su permiso:

    estado     infraestructura.consultar
    encender   infraestructura.encender
    apagar     infraestructura.apagar
    reiniciar  infraestructura.reiniciar

(y ademas app.acceder). El permiso se comprueba ANTES de preguntar nada a EC2.
Si Supabase no responde se contesta 503 y no se ejecuta nada: nunca se permite
por no poder comprobar. 401 = identidad, 403 = permiso, sin decir si el usuario
existe. La instancia la fija AR_INSTANCIA_ID; el cliente no puede elegirla.

ORDEN DE LAS COMPUERTAS Y LO QUE PROTEGE CADA UNA
-------------------------------------------------
    0. Servicio Lambda   concurrencia reservada (lambda_encendido.tf). Se
                         aplica ANTES de que corra una linea de este codigo.
    1. Metodo            solo POST; el resto es 405. Sin red, sin EC2.
    2. Configuracion     sin URL o clave de Supabase, 503.
    3. Forma del JWT     tres segmentos no vacios, hasta 8192 caracteres; si no,
                         401. Sin red, sin EC2.
    4. Supabase          rpc/mi_sesion valida firma, habilitado y permisos.
    5. EC2               solo con identidad y permiso comprobados.

El limite honesto: las compuertas 1 a 3 evitan que lo que no tiene forma de
credencial gaste trabajo util, pero NO evitan que alguien con una cadena
"a.b.c" ocupe un hueco hasta 3 s en la compuerta 4, ni que las invocaciones que
sobren de la concurrencia reservada reciban 429 sin llegar aqui (compuerta 0).
Con reserva 2, un desconocido que mande unas dos peticiones por segundo con
forma de JWT puede hacer que el boton de encender reciba 429. Lo que si se
mantiene es que nunca consigue ejecutar nada: sin JWT y permiso validos no hay
llamada a EC2. La mitigacion (subir la reserva y avisar por Throttles) esta
propuesta, sin aplicar, en lambda_encendido.tf.

Nada de esto depende de CORS. CORS lo cumplen los navegadores; curl lo ignora.
La autorizacion es el JWT y el permiso, y el metodo se comprueba aqui.

AUDITORIA
---------
Cada peticion deja una linea JSON en CloudWatch con uuid, correo, accion,
resultado y el identificador de solicitud. Nunca el token.

ACCIONES
--------
    POST /  {"accion": "estado"}                         no toca nada
    POST /  {"accion": "encender"}                       arranca si esta apagada
    POST /  {"accion": "apagar", "confirmado": true}     detiene si esta encendida
    POST /  {"accion": "reiniciar", "confirmado": true}  reinicia si esta encendida

Apagar y reiniciar exigen "confirmado": true en el cuerpo. La Lambda no puede
saber si hay clases en curso (Guacamole vive dentro de la instancia, que puede
estar apagada), asi que no puede decidir por la persona; lo que si puede es
negarse a cortar la clase por un toque accidental. Mostrar las sesiones activas
antes de pedir la confirmacion es trabajo de la app, que las lee de la API.
"""

import base64
import binascii
import json
import logging
import os

import boto3
from botocore.exceptions import ClientError

import autorizacion_supabase as autz

ID_INSTANCIA = os.environ["AR_INSTANCIA_ID"]
# Sin URL o sin clave, autorizar no puede comprobar nada y todo da 503.
URL_SUPABASE = os.environ.get("AR_SUPABASE_URL", "")
CLAVE_PUBLICABLE = os.environ.get("AR_SUPABASE_CLAVE_PUBLICABLE", "")

PERMISOS = {
    "estado": "infraestructura.consultar",
    "encender": "infraestructura.encender",
    "apagar": "infraestructura.apagar",
    "reiniciar": "infraestructura.reiniciar",
}
ACCIONES_VALIDAS = list(PERMISOS)
ACCIONES_CON_CONFIRMACION = ("apagar", "reiniciar")

ec2 = boto3.client("ec2")

registro = logging.getLogger("ar.encender")
registro.setLevel(logging.INFO)


def responder(codigo, cuerpo):
    return {
        "statusCode": codigo,
        "headers": {
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "no-store",
        },
        "body": json.dumps(cuerpo, ensure_ascii=False),
    }


def cuerpo_json(evento):
    """
    Cuerpo de la peticion como diccionario.

    OJO CON isBase64Encoded. Una Function URL entrega el cuerpo en base64
    cuando el Content-Type no le parece texto, y con curl sin cabecera eso
    incluye un JSON perfectamente valido. Si no se mira esa bandera,
    json.loads recibe la cadena en base64, lanza ValueError, y la accion cae
    al valor por defecto: la funcion contesta 200 con el estado en lugar de
    encender, o acepta una accion invalida en vez de rechazarla. Pasa
    silenciosamente, porque el token va en la cabecera y la autenticacion si
    funciona.
    """
    bruto = evento.get("body") or "{}"

    if evento.get("isBase64Encoded"):
        try:
            bruto = base64.b64decode(bruto).decode("utf-8")
        except (binascii.Error, UnicodeDecodeError, ValueError):
            return {}

    try:
        datos = json.loads(bruto)
    except (ValueError, TypeError):
        return {}

    return datos if isinstance(datos, dict) else {}


def token_bearer(evento):
    """JWT de "Authorization: Bearer <jwt>", o "" si falta o esta mal formado."""
    cabeceras = {k.lower(): v for k, v in (evento.get("headers") or {}).items()}
    valor = cabeceras.get("authorization", "")
    if not isinstance(valor, str):
        return ""
    partes = valor.strip().split(None, 1)
    if len(partes) != 2 or partes[0].lower() != "bearer":
        return ""
    return partes[1].strip()


def auditar(evento, contexto, sesion, accion, codigo, resultado):
    """Una linea JSON por peticion. Jamas incluye el token."""
    id_solicitud = getattr(contexto, "aws_request_id", None)
    if not id_solicitud:
        id_solicitud = ((evento.get("requestContext") or {})
                        .get("requestId"))
    registro.info(json.dumps({
        "evento": "auditoria_encendido",
        "usuario_id": (sesion or {}).get("usuario_id"),
        "correo": (sesion or {}).get("correo"),
        "accion": accion,
        "resultado": resultado,
        "codigo": codigo,
        "solicitud": id_solicitud,
    }, ensure_ascii=False))


def estado_instancia():
    r = ec2.describe_instances(InstanceIds=[ID_INSTANCIA])
    inst = r["Reservations"][0]["Instances"][0]
    return {
        "instancia": ID_INSTANCIA,
        "estado": inst["State"]["Name"],
        "ip_publica": inst.get("PublicIpAddress"),
    }


def metodo_http(evento):
    """Metodo de la peticion segun el formato 2.0 de la Function URL, o None.

    None solo ocurre con eventos sinteticos (pruebas, invocacion directa desde
    la consola): una Function URL real siempre lo trae.
    """
    http = (evento.get("requestContext") or {}).get("http") or {}
    metodo = http.get("method")
    return metodo.upper() if isinstance(metodo, str) else None


def lambda_handler(evento, contexto):
    # 1. Metodo, antes de leer el cuerpo y antes de cualquier otra cosa. Esta
    #    puerta NO depende de CORS: CORS lo aplican los navegadores y la propia
    #    Function URL, y curl se lo salta. Un GET, PUT o DELETE con un cuerpo
    #    adecuado encenderia o apagaria igual que un POST, y cambiar de estado
    #    por GET es justo lo que la API decidio no hacer. OPTIONS (preflight)
    #    lo contesta la Function URL con su configuracion de CORS y no llega
    #    aqui. Si el campo falta se deja pasar, para los eventos sinteticos.
    metodo = metodo_http(evento)
    if metodo is not None and metodo != "POST":
        auditar(evento, contexto, None, "desconocida", 405,
                "metodo_no_permitido")
        resp = responder(405, {"error": "Metodo no permitido"})
        resp["headers"]["Allow"] = "POST"
        return resp

    cuerpo = cuerpo_json(evento)
    # El cliente controla este texto y se escribe en CloudWatch antes de
    # autenticar: se recorta, y a la auditoria solo llega si es una accion real.
    accion = str(cuerpo.get("accion", "estado")).lower()[:32]
    permiso = PERMISOS.get(accion)
    accion_log = accion if accion in PERMISOS else "desconocida"

    if not URL_SUPABASE or not CLAVE_PUBLICABLE:
        # Mal configurada: no se puede comprobar nada, asi que no se hace nada.
        auditar(evento, contexto, None, accion_log, 503, "sin_configuracion")
        return responder(503, {"error": "No se pudo comprobar la autorizacion",
                               "motivo": "sin_configuracion"})

    # 2. Forma de la credencial, sin red. Lo que no tiene forma de JWT no puede
    #    ser valido, asi que se rechaza aqui y no ocupa un hueco de la
    #    concurrencia durante la consulta a Supabase (hasta 3 s). Es la misma
    #    comprobacion que hace consultar_sesion; se repite a la vista para que
    #    el orden (forma, luego red, luego EC2) no dependa de un detalle interno.
    token = token_bearer(evento)
    if not token or not autz.forma_de_jwt(token):
        motivo = "sin_token" if not token else "formato"
        auditar(evento, contexto, None, accion_log, 401, motivo)
        return responder(401, {"error": "No autorizado"})

    try:
        # verificar_local=False y cache=None: la firma la valida Supabase en
        # esta misma llamada y nada se guarda, para que revocar sea inmediato.
        # Una accion desconocida (permiso None) solo comprueba identidad y
        # app.acceder, asi que un anonimo no averigua nada con ella.
        sesion = autz.autorizar(
            token, permiso,
            url_supabase=URL_SUPABASE, clave_publicable=CLAVE_PUBLICABLE,
            verificar_local=False, cache=None)
    except autz.ErrorAutorizacion as e:
        # La identidad (si se conoce) sale de la sesion ya consultada, nunca
        # del token.
        auditar(evento, contexto, getattr(e, "sesion", None), accion_log,
                e.codigo_http, e.motivo)
        if e.codigo_http == 503:
            # No se pudo comprobar: no se ejecuta nada. El motivo SI se
            # devuelve: habla del estado de nuestra infraestructura, no del
            # token, y la app lo necesita para distinguir "Supabase no
            # responde" de "el servidor no responde" (ApiError.supabaseCaido).
            return responder(503, {"error": "No se pudo comprobar la autorizacion",
                                   "motivo": e.motivo})
        if e.codigo_http == 403:
            # MISMO CUERPO para "no tiene perfil", "deshabilitado" y "sin
            # permiso", a proposito. Distinguirlos no le sirve de nada a la app
            # (solo lee el motivo de los 503) y en cambio contaria el estado de
            # una cuenta a quien tenga un JWT. El motivo si queda en la
            # auditoria de CloudWatch, que es donde hace falta.
            # Lo fija test_jwt_valido_sin_perfil_es_403_y_no_dice_si_existe.
            return responder(403, {"error": "Sin permiso"})
        # 401 sin detalle: no se confirma si el token existe ni si esta mal
        # formado, caducado o revocado.
        return responder(401, {"error": "No autorizado"})
    except Exception:
        # Fallo inesperado al comprobar: se rechaza, jamas se permite.
        registro.exception("fallo inesperado al autorizar")
        auditar(evento, contexto, None, accion_log, 503, "error_interno")
        return responder(503, {"error": "No se pudo comprobar la autorizacion",
                               "motivo": "error_interno"})

    respuesta, resultado = ejecutar(accion, cuerpo.get("confirmado") is True)
    auditar(evento, contexto, sesion, accion_log, respuesta["statusCode"],
            resultado)
    return respuesta


def ejecutar(accion, confirmado):
    """Ejecuta una accion ya autorizada. Devuelve (respuesta, resultado)."""
    if accion not in ACCIONES_VALIDAS:
        return responder(400, {"error": "Accion no reconocida",
                               "validas": ACCIONES_VALIDAS}), "accion_invalida"

    # Antes de mirar EC2: sin confirmacion no se corta nada.
    if accion in ACCIONES_CON_CONFIRMACION and not confirmado:
        return responder(400, {
            "error": "Falta la confirmacion",
            "requiere_confirmacion": True,
            "mensaje": "Esta accion interrumpe las sesiones activas. "
                       "Enviala con \"confirmado\": true.",
        }), "sin_confirmar"

    try:
        actual = estado_instancia()
    except ClientError as e:
        return responder(502, {"error": "No se pudo consultar la instancia",
                               "detalle": e.response["Error"]["Code"]}), "error_aws"

    if accion == "estado":
        return responder(200, actual), "consultado"

    if accion == "apagar":
        if actual["estado"] == "stopped":
            return responder(200, dict(actual, mensaje="Ya estaba apagada")),                 "sin_cambios"

        if actual["estado"] == "stopping":
            return responder(200, dict(actual, mensaje="Ya se esta apagando")),                 "sin_cambios"

        if actual["estado"] != "running":
            return responder(409, dict(
                actual, mensaje="No se puede apagar desde este estado")),                 "estado_no_permitido"

        try:
            ec2.stop_instances(InstanceIds=[ID_INSTANCIA])
        except ClientError as e:
            return responder(502, {"error": "No se pudo apagar",
                                   "detalle": e.response["Error"]["Code"]}),                 "error_aws"

        return responder(200, {
            "instancia": ID_INSTANCIA,
            "estado": "stopping",
            "mensaje": "Apagando el servidor.",
        }), "apagando"

    if accion == "reiniciar":
        if actual["estado"] != "running":
            return responder(409, dict(
                actual,
                mensaje="El servidor debe estar encendido para reiniciarlo")),                 "estado_no_permitido"

        try:
            ec2.reboot_instances(InstanceIds=[ID_INSTANCIA])
        except ClientError as e:
            return responder(502, {"error": "No se pudo reiniciar",
                                   "detalle": e.response["Error"]["Code"]}),                 "error_aws"

        return responder(200, {
            "instancia": ID_INSTANCIA,
            "estado": "running",
            "operacion": "reiniciando",
            "listo_en_seg": 120,
            "mensaje": "Reiniciando. El portal tarda entre uno y dos minutos.",
        }), "reiniciando"

    if actual["estado"] == "running":
        return responder(200, dict(actual, mensaje="Ya estaba encendida")),             "sin_cambios"

    # Un segundo toque mientras arranca no es un error: es idempotente.
    if actual["estado"] == "pending":
        return responder(200, dict(
            actual, mensaje="Ya se esta encendiendo",
            listo_en_seg=120)), "sin_cambios"

    # "stopping" es transitorio: StartInstances falla mientras la instancia
    # termina de apagarse, y el error no explica eso. Se responde 409 para que
    # la aplicacion reintente en lugar de mostrar un fallo.
    if actual["estado"] in ("stopping", "shutting-down"):
        return responder(409, dict(
            actual, mensaje="Se esta apagando. Reintenta en un minuto.")),             "transitorio"

    if actual["estado"] != "stopped":
        return responder(409, dict(
            actual, mensaje="No se puede encender desde este estado")),             "estado_no_permitido"

    try:
        ec2.start_instances(InstanceIds=[ID_INSTANCIA])
    except ClientError as e:
        return responder(502, {"error": "No se pudo encender",
                               "detalle": e.response["Error"]["Code"]}),             "error_aws"

    return responder(200, {
        "instancia": ID_INSTANCIA,
        "estado": "pending",
        # El sistema operativo tarda mas que el cambio de estado de EC2. Se
        # devuelve para que la aplicacion muestre una espera realista en vez de
        # dar por hecho que el portal ya responde.
        "listo_en_seg": 120,
        "mensaje": "Encendiendo. El portal tarda entre uno y dos minutos.",
    }), "encendiendo"
