##############################################################################
# Copias de seguridad del volumen del laboratorio (NUB-01)
#
# ESTO NO ESTA APLICADO. Requiere un "terraform apply" autorizado por Angel.
# Hasta entonces no existe ni un snapshot: el volumen raiz lleva
# delete_on_termination = true (ec2.tf) y todo el laboratorio vive en el:
# Guacamole con su base MariaDB, los proyectos de GNS3, los escritorios VNC y
# las entregas de los alumnos. Un destroy, un taint o un cambio de ami_id
# (que recrea la instancia) lo borra sin dejar nada que restaurar.
#
# Que hace: Data Lifecycle Manager saca un snapshot diario y conserva los 7
# ultimos. Se eligio DLM y no un aws_ebs_snapshot suelto porque este ultimo
# hace UNA copia en el apply y no se repite; y no AWS Backup porque pide
# vault, plan y seleccion, tres recursos mas para el mismo resultado.
#
# Como encuentra el volumen: por etiqueta, NO por vol-xxxx. Si la instancia se
# recrea, el volumen nuevo recibe la misma etiqueta Name y la politica lo
# recoge sola; con un ID fijo se quedaria apuntando a un volumen que ya no
# existe. La etiqueta sale de ec2.tf (root_block_device.tags) y en el estado
# actual el volumen es vol-0039ecd3386f81c18, Name = demo-ar-root-1.1.
#
# Plan esperado al aplicarlo: "3 to add" (rol, adjunto de politica y politica
# DLM), 0 to change, 0 to destroy. Si el plan toca la instancia, algo mas
# esta mezclado y no se debe aplicar.
#
# Coste: el primer snapshot copia los ~30 GB usados y los siguientes solo los
# bloques que cambian; con retencion de 7 sale en centavos de dolar al mes
# frente a un presupuesto de 25 USD. No se ha medido el tamano real.
#
# NO COMPROBADO: que la clave KMS del volumen (la que usa encrypted = true)
# acepte a este rol. Con la clave administrada por AWS (aws/ebs) lo hace; si
# fuera una clave propia, habria que anadir el rol a su politica. Se sabra en
# la primera ejecucion de la politica (estado de la politica en la consola de
# DLM) y no antes.
##############################################################################

data "aws_iam_policy_document" "dlm_asumir" {
  statement {
    sid     = "DLMAsumeElRol"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["dlm.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "dlm_snapshots" {
  name               = "${local.prefix}-dlm-snapshots-${local.suffix_plano}"
  assume_role_policy = data.aws_iam_policy_document.dlm_asumir.json
}

# Politica administrada por AWS para DLM: crear, copiar, etiquetar y borrar
# snapshots. Es la oficial y evita mantener a mano una lista de permisos de EC2.
resource "aws_iam_role_policy_attachment" "dlm_snapshots" {
  role       = aws_iam_role.dlm_snapshots.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

resource "aws_dlm_lifecycle_policy" "volumen_laboratorio" {
  description        = "Snapshot diario del volumen del laboratorio con retencion de 7"
  execution_role_arn = aws_iam_role.dlm_snapshots.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]

    # Solo los volumenes con esta etiqueta: la misma que ec2.tf pone al disco
    # raiz. No tocar un volumen ajeno de la cuenta es la razon del filtro.
    target_tags = {
      Name = "${local.prefix}-root-${local.suffix}"
    }

    schedule {
      name = "diario-retencion-7"

      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        # 09:00 UTC = 03:00 en Ciudad de Mexico: sin clases, y los
        # escritorios casi sin escritura. DLM puede tardar hasta una hora en
        # arrancar a partir de esta hora.
        times = ["09:00"]
      }

      retain_rule {
        count = 7
      }

      # Etiquetas para localizar el snapshot al restaurar sin adivinar fechas.
      tags_to_add = {
        SnapshotCreator = "dlm-${local.prefix}"
        Origen          = "volumen-laboratorio"
      }

      # Hereda las etiquetas del volumen (Name, Project, Version).
      copy_tags = true
    }
  }
}

output "snapshots_politica_id" {
  description = "ID de la politica DLM que respalda el volumen del laboratorio."
  value       = aws_dlm_lifecycle_policy.volumen_laboratorio.id
}
