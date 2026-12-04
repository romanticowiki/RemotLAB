##############################################################################
# AWS Systems Manager: acceso administrativo sin puerto 22
#
# Requerimiento "Refuerzo de seguridad del sistema":
#   "migracion del acceso administrativo de SSH con IP fija a AWS Session
#    Manager [...] eliminando la necesidad de abrir el puerto 22 y de mantener
#    actualizada la direccion IP del administrador en el security group".
#
# ESTO NO CIERRA EL PUERTO 22 TODAVIA, Y ES DELIBERADO.
#
# Session Manager se instala primero y se comprueba que funciona; solo despues
# tiene sentido quitar las reglas del 22. Cerrarlo en el mismo cambio que lo
# habilita deja sin camino de vuelta si el agente no se registra: no habria ni
# SSH ni Session Manager.
#
# Cuando este verificado, el camino es vaciar admin_cidrs... salvo que la
# variable exige al menos una entrada justamente para no perder el acceso por
# descuido. Entonces habra que quitar las reglas del security group a mano,
# como un cambio propio y consciente.
#
# Ventaja adicional sobre el SSH: cada sesion de Session Manager queda
# registrada en CloudTrail con quien la abrio, algo que una conexion SSH con
# clave compartida no da.
##############################################################################

data "aws_iam_policy_document" "ec2_asumir" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instancia_ssm" {
  name               = "${local.prefix}-ec2-ssm-${local.suffix}"
  assume_role_policy = data.aws_iam_policy_document.ec2_asumir.json

  tags = {
    Name = "${local.prefix}-ec2-ssm-rol-${local.suffix}"
  }
}

# Politica gestionada por AWS, no una propia. Aqui si conviene: son los
# permisos minimos que el agente necesita para registrarse y recibir ordenes,
# AWS los mantiene al dia, y escribirla a mano significaria perseguir cambios
# del servicio.
resource "aws_iam_role_policy_attachment" "instancia_ssm" {
  role       = aws_iam_role.instancia_ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "instancia_ssm" {
  name = "${local.prefix}-ec2-ssm-${local.suffix}"
  role = aws_iam_role.instancia_ssm.name

  tags = {
    Name = "${local.prefix}-ec2-ssm-perfil-${local.suffix}"
  }
}
