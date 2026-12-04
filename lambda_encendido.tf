##############################################################################
# Encendido bajo demanda: Lambda + Function URL + IAM
#
# Requerimiento "Apagado automatico y encendido bajo demanda".
#
# El apagado vive dentro de la instancia (rol de Ansible "apagado"). Esto es la
# otra mitad: lo que permite volver a encenderla desde la aplicacion movil sin
# entrar a la consola de AWS y sin que el telefono tenga credenciales de AWS.
#
# Se usa Function URL y no API Gateway a proposito: el requerimiento lo pide
# asi para no anadir coste. Lambda da un millon de invocaciones gratuitas al
# mes de forma permanente, no solo durante el primer ano.
##############################################################################

# Datos publicos por diseno de Supabase (van tambien en la app). La URL y la
# clave publicable NO son secretos; la clave de servicio no entra aqui jamas.
variable "lambda_supabase_url" {
  description = "URL del proyecto de Supabase que valida los JWT de la Lambda."
  type        = string
  default     = "https://dhhwqxlrzimtiawosyrs.supabase.co"
}

variable "lambda_supabase_clave_publicable" {
  description = "Clave publicable de Supabase (publica por diseno, no es secreto)."
  type        = string
  default     = "sb_publishable__gUGa612juoaft34Xa5GGw_9I3jrS56"
}

variable "lambda_supabase_emisor" {
  description = "Emisor (iss) esperado en los JWT de Supabase."
  type        = string
  default     = "https://dhhwqxlrzimtiawosyrs.supabase.co/auth/v1"
}

# El zip se construye en el apply desde el directorio lambda/. Entran
# encender.py y autorizacion_supabase.py (el modulo compartido); las pruebas y
# la cache de Python se excluyen. Todo es biblioteca estandar: no hay layer.
data "archive_file" "encender" {
  type        = "zip"
  source_dir  = "${path.module}/lambda"
  excludes    = ["test_*.py", "__pycache__", "__pycache__/*"]
  output_path = "${path.module}/.terraform/tmp/encender.zip"
}

data "aws_iam_policy_document" "lambda_asumir" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda_encendido" {
  name               = "${local.prefix}-lambda-encendido-${local.suffix}"
  assume_role_policy = data.aws_iam_policy_document.lambda_asumir.json

  tags = {
    Name = "${local.prefix}-lambda-rol-${local.suffix}"
  }
}

data "aws_iam_policy_document" "lambda_encendido" {
  # CONTROLAR: limitado a ESTA instancia por su ARN. Si manana hay otra
  # instancia en la cuenta, esta Lambda no la puede tocar.
  statement {
    sid = "ControlarSoloEstaInstancia"
    actions = [
      "ec2:StartInstances",
      "ec2:StopInstances",
      "ec2:RebootInstances",
    ]
    resources = [aws_instance.demo_ar_ec2.arn]
  }

  # CONSULTAR: ec2:DescribeInstances NO admite permisos a nivel de recurso en
  # IAM, asi que el unico valor valido es "*". No es una concesion por pereza:
  # el API de AWS no permite acotarlo. El dano posible se limita a leer
  # metadatos de instancias de esta misma cuenta, y el codigo de la funcion
  # solo consulta el id que lleva fijado en su variable de entorno.
  statement {
    sid       = "ConsultarEstado"
    actions   = ["ec2:DescribeInstances"]
    resources = ["*"]
  }

  # Sus propios logs, acotados a su grupo. No se usa la politica gestionada
  # AWSLambdaBasicExecutionRole porque esa permite crear cualquier grupo de
  # logs de la cuenta.
  statement {
    sid     = "SusPropiosLogs"
    actions = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [
      "${aws_cloudwatch_log_group.lambda_encendido.arn}:*",
    ]
  }
}

resource "aws_iam_role_policy" "lambda_encendido" {
  name   = "${local.prefix}-lambda-encendido-${local.suffix}"
  role   = aws_iam_role.lambda_encendido.id
  policy = data.aws_iam_policy_document.lambda_encendido.json
}

# Se declara explicitamente en vez de dejar que Lambda lo cree sola: asi tiene
# retencion y desaparece con el destroy. Un grupo creado por Lambda se queda
# con retencion infinita y sobrevive al terraform destroy.
resource "aws_cloudwatch_log_group" "lambda_encendido" {
  name              = "/aws/lambda/${local.prefix}-encender-${local.suffix_plano}"
  retention_in_days = var.lambda_log_retencion_dias

  tags = {
    Name = "${local.prefix}-lambda-logs-${local.suffix}"
  }
}

resource "aws_lambda_function" "encender" {
  function_name = "${local.prefix}-encender-${local.suffix_plano}"
  description   = "Enciende la instancia de Aula Remota desde la app movil"

  role    = aws_iam_role.lambda_encendido.arn
  handler = "encender.lambda_handler"
  runtime = "python3.13"

  filename         = data.archive_file.encender.output_path
  source_code_hash = data.archive_file.encender.output_base64sha256

  timeout     = 15
  memory_size = 128

  # LIMITE DE CONCURRENCIA A PROPOSITO.
  #
  # La Function URL es publica (AuthType NONE, ver abajo). Con la concurrencia
  # acotada, alguien que descubra la URL no puede usarla para generar coste ni
  # para martillear la API de EC2: las invocaciones de mas se rechazan. Dos es
  # de sobra para una app que la llama cuando el usuario pulsa un boton.
  #
  # LO QUE ESTO NO RESUELVE (NUB-07). El limite lo aplica el servicio de Lambda
  # ANTES de que corra una linea de encender.py: las invocaciones que sobran
  # reciben 429 sin llegar a la validacion. El codigo rechaza sin red todo lo
  # que no tiene forma de JWT y todo lo que no es POST, pero una cadena "a.b.c"
  # llega a Supabase y ocupa un hueco hasta 3 s. Con 2 huecos, unas dos
  # peticiones por segundo de un desconocido bastan para que el boton de
  # encender reciba 429. No consigue ejecutar nada (sin JWT y permiso validos no
  # hay llamada a EC2); consigue estorbar. Es un limite de coste, no de
  # disponibilidad. Mitigacion propuesta, SIN APLICAR, al final del fichero.
  reserved_concurrent_executions = 2

  environment {
    variables = {
      AR_INSTANCIA_ID = aws_instance.demo_ar_ec2.id

      # La autorizacion la decide Supabase con el JWT de cada persona. AR_TOKEN
      # (token estatico compartido) ya no existe.
      AR_SUPABASE_URL              = var.lambda_supabase_url
      AR_SUPABASE_CLAVE_PUBLICABLE = var.lambda_supabase_clave_publicable
      AR_SUPABASE_EMISOR           = var.lambda_supabase_emisor
    }
  }

  tags = {
    Name = "${local.prefix}-lambda-encender-${local.suffix}"
  }

  # Sin esto, la primera invocacion puede crear el grupo de logs por su cuenta
  # con la configuracion por defecto y Terraform se encuentra el recurso ya
  # existente.
  depends_on = [
    aws_cloudwatch_log_group.lambda_encendido,
    aws_iam_role_policy.lambda_encendido,
  ]
}

# AUTHORIZATION_TYPE = NONE, EXPLICADO.
#
# La alternativa es AWS_IAM, que obliga a firmar cada peticion con SigV4 y por
# tanto a tener credenciales de AWS en el telefono: exactamente lo que el
# requerimiento prohibe. La autenticacion se hace con el JWT de Supabase de cada
# persona (Authorization: Bearer), que el codigo valida contra Supabase y cuyo
# permiso comprueba antes de tocar EC2.
#
# Lo que protege esta URL:
#   - El JWT y el permiso vigente de la persona (revocable al instante).
#   - La concurrencia reservada de la funcion.
#   - Un rol que solo puede controlar UNA instancia y leer metadatos.
# Lo que no protege: que la URL es publica. Quien la tenga puede
# intentar peticiones, que sin un JWT valido con permiso devuelven 401 o 403.
#
# CORS NO ES AUTENTICACION. Lo aplican los navegadores; curl lo ignora, asi que
# allow_origins ["*"] no abre nada ni cerrarlo protegeria nada. Por eso el
# metodo (solo POST, 405 para el resto) y el JWT se comprueban en el codigo de
# la funcion, y no se apoyan en esta configuracion.
resource "aws_lambda_function_url" "encender" {
  function_name      = aws_lambda_function.encender.function_name
  authorization_type = "NONE"

  cors {
    allow_origins = ["*"]
    allow_methods = ["POST"]
    allow_headers = ["content-type", "authorization"]
    max_age       = 300
  }
}


# -----------------------------------------------------------------------------
# PROPUESTA NUB-07, SIN APLICAR. Todo lo de abajo esta comentado a proposito:
# aplicarlo es decision de Angel, en una ventana aparte, con `terraform plan`
# delante. Nada de esto se ha ejecutado.
#
# 1) Subir reserved_concurrent_executions de 2 a 10 (linea de arriba). Sigue
#    acotando el coste (10 x 15 s de maximo es calderilla) y deja hueco para
#    que una peticion legitima entre aunque alguien martillee la URL.
#    OJO ANTES DE APLICAR: AWS exige que queden al menos 10 ejecuciones SIN
#    reservar en la cuenta. Con el limite por defecto de las cuentas nuevas (10)
#    reservar 10 falla; no se ha comprobado la cuota de esta cuenta. Consultarla
#    primero con `aws lambda get-account-settings` (solo lectura).
#
# 2) Alarma sobre Throttles, para enterarse de que alguien martillea la URL
#    antes de que el laboratorio no arranque en plena clase. Reutiliza el correo
#    del presupuesto (var.budget_email) y, como aquel, no se crea sin correo.
#
# resource "aws_sns_topic" "lambda_encendido_alertas" {
#   count = var.budget_email == "" ? 0 : 1
#   name  = "${local.prefix}-lambda-encendido-alertas-${local.suffix_plano}"
# }
#
# # El correo recibe un mensaje de confirmacion que hay que aceptar a mano.
# resource "aws_sns_topic_subscription" "lambda_encendido_alertas" {
#   count     = var.budget_email == "" ? 0 : 1
#   topic_arn = aws_sns_topic.lambda_encendido_alertas[0].arn
#   protocol  = "email"
#   endpoint  = var.budget_email
# }
#
# resource "aws_cloudwatch_metric_alarm" "lambda_encendido_throttles" {
#   count               = var.budget_email == "" ? 0 : 1
#   alarm_name          = "${local.prefix}-lambda-encendido-throttles-${local.suffix}"
#   alarm_description   = "Invocaciones rechazadas por el limite de concurrencia de la Lambda de encendido"
#   namespace           = "AWS/Lambda"
#   metric_name         = "Throttles"
#   dimensions          = { FunctionName = aws_lambda_function.encender.function_name }
#   statistic           = "Sum"
#   period              = 300
#   evaluation_periods  = 1
#   threshold           = 5
#   comparison_operator = "GreaterThanOrEqualToThreshold"
#   treat_missing_data  = "notBreaching"
#   alarm_actions       = [aws_sns_topic.lambda_encendido_alertas[0].arn]
# }
