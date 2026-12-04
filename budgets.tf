##############################################################################
# AWS Budgets: aviso de gasto
#
# Requerimiento "Refuerzo de seguridad del sistema": "crearse un presupuesto
# mensual con alertas por correo electronico al 50 % y al 80 % del consumo
# esperado".
#
# LAS ALERTAS NO DETIENEN EL GASTO, SOLO AVISAN. Lo dice el propio
# requerimiento y conviene no confundirlo: esto no es un tope, es un correo.
# El control real del gasto es el apagado automatico.
#
# El presupuesto no se crea si no hay correo configurado (ver count), para que
# el despliegue no falle en una cuenta donde todavia no se ha decidido a quien
# avisar.
##############################################################################

resource "aws_budgets_budget" "mensual" {
  count = var.budget_email == "" ? 0 : 1

  name         = "${local.prefix}-mensual-${local.suffix}"
  budget_type  = "COST"
  limit_amount = var.budget_limite_usd
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # ACTUAL y no FORECASTED en el primer umbral: la prevision de AWS es
  # erratica los primeros dias del mes, cuando hay pocos datos, y dispara
  # avisos falsos. Al 50 % interesa saber lo que YA se gasto.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  # Tercer aviso sobre la PREVISION, que no pide el requerimiento pero es el
  # unico que llega con tiempo de reaccionar: a mitad de mes ya hay datos
  # suficientes para que la prevision valga algo, y avisa antes de rebasar en
  # lugar de cuando ya se rebaso.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}
