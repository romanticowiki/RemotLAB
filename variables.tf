variable "aws_region" {
  description = "Region de AWS. El original vive en us-east-1 (visto en SubnetArn y AvailabilityZone)."
  type        = string
  default     = "us-east-1"
}

variable "vpc_cidr" {
  description = "CIDR IPv4 de la VPC. Original: Vpcs[0].CidrBlock."
  type        = string
  default     = "10.0.77.0/24"
}

variable "subnet_cidr" {
  description = "CIDR IPv4 de la subnet publica. Original: Subnets[0].CidrBlock."
  type        = string
  default     = "10.0.77.0/26"
}

variable "availability_zone" {
  description = "AZ de la subnet y por tanto de la instancia. Original: us-east-1a."
  type        = string
  default     = "us-east-1a"
}

variable "private_ip" {
  description = <<-EOT
    IP privada fija de la instancia, dentro de subnet_cidr.

    Se fija a la MISMA que tenia la instancia original (10.0.77.58) a proposito:
    el dump de la base de datos de Guacamole guarda las conexiones VNC apuntando
    a esa direccion, asi que restaurarlo funciona sin editar una sola linea del
    .sql. No hay conflicto porque las IPs privadas solo son unicas dentro de una
    VPC, y la original vive en otra VPC distinta.

    Beneficio adicional: la IP privada deja de cambiar en cada reconstruccion.

    Restricciones: debe estar dentro de 10.0.77.0/26 (o sea .0 a .63) y evitar las
    cinco que AWS reserva (.0, .1, .2, .3 y .63).

    OJO: cambiar este valor RECREA la instancia. La IP privada primaria de una ENI
    no se puede modificar en caliente. El DNS publico se autocorrige al arrancar.
  EOT
  type        = string
  default     = "10.0.77.58"
}

variable "instance_type" {
  description = <<-EOT
    Tipo de instancia EC2. Original: m7i-flex.large.
    Cambiarlo aqui (o en terraform.tfvars) NO recrea la instancia: Terraform la
    para, la modifica y la vuelve a arrancar. El volumen raiz se conserva; AWS
    asigna otra IPv4 publica y el timer de Cloudflare corrige el registro A.
  EOT
  type        = string
  default     = "m7i-flex.large"
}

variable "ami_id" {
  # Poner un ID concreto solo si quieres fijar una AMI. Ver ami.tf.
  description = "AMI de la instancia. Original: ImageId ami-0030e4319cbf4dbf2 (Linux/UNIX, x86_64)."
  type        = string
  nullable    = true
  default     = null # null => se busca la Ubuntu 22.04 oficial (ver ami.tf)
}

variable "key_pair_name" {
  description = <<-EOT
    Nombre de un key pair YA EXISTENTE en la cuenta. Original: ssh-key-ar-desu.
    Terraform solo lo referencia, nunca lo crea ni lo borra, asi que no afecta al destroy.
    Poner null para crear la instancia sin acceso SSH por clave.
  EOT
  type        = string
  default     = "aula-remota-key-nueva"
}

variable "root_volume_size" {
  description = "Tamano del volumen raiz en GB. 30 GB gp3 es el limite del free tier."
  type        = number
  default     = 30
}

variable "admin_cidrs" {
  description = <<-EOT
    Ubicaciones desde las que se administra el laboratorio, como
    { etiqueta = "CIDR" }. Se abren el puerto 22 (SSH) y el 81 para cada una.

    Antes esto era una sola cadena (admin_cidr) y habia que reeditarla cada vez
    que se cambiaba de red: al pasar de casa a la escuela se perdia el acceso
    desde la anterior. Siendo un mapa, se conservan todas las ubicaciones
    habituales a la vez y cada regla queda etiquetada con su nombre en la
    consola de AWS.

    Se gestiona con scripts/actualizar-ip-admin.ps1, que anade o actualiza una
    entrada sin tocar las demas. Tambien se puede editar a mano.

    Las IPs domesticas cambian cada pocos dias. Comprueba la actual con:
      .\scripts\actualizar-ip-admin.ps1 -SoloMostrar
  EOT
  type        = map(string)

  default = {
    casa = "203.0.113.10/32"
  }

  validation {
    condition     = length(var.admin_cidrs) > 0
    error_message = "Tiene que haber al menos una ubicacion, o nadie podra entrar por SSH."
  }

  validation {
    condition     = alltrue([for c in values(var.admin_cidrs) : can(cidrnetmask(c))])
    error_message = "Alguna entrada no es un CIDR valido. Formato: \"203.0.113.0/24\"."
  }

  # Red de seguridad: un 0.0.0.0/0 aqui abriria el puerto 22 a todo internet.
  # Es un error facil de cometer al depurar un problema de acceso y dificil de
  # notar despues.
  validation {
    condition = !anytrue([
      for c in values(var.admin_cidrs) : can(regex("^0\\.0\\.0\\.0/0$", c))
    ])
    error_message = "0.0.0.0/0 abriria SSH a internet entero. Usa el CIDR de tu red."
  }
}

variable "lab_fqdn" {
  description = <<-EOT
    Nombre publico de la instancia en Cloudflare. Terraform no guarda el token
    DNS: el rol Ansible dns_dinamico consulta la IPv4 efimera mediante IMDSv2 y
    actualiza este registro automaticamente tras cada stop/start.

    Es el nombre EXACTO para el que Caddy solicita el certificado.
  EOT
  type        = string
  default     = "lab.aulasremotas.net"
}

variable "api_expuesta" {
  description = <<-EOT
    Abre el puerto 8000 al exterior para que la app movil llegue a la API.

    TEMPORAL: el token viaja en HTTP plano. Ponlo en false en cuanto la API
    este publicada detras de Nginx Proxy Manager sobre el 443.
  EOT
  type        = bool
  default     = true
}

variable "guacamole_expuesto" {
  description = <<-EOT
    Abre el puerto 8080 al exterior: el portal de Guacamole.

    La app movil no implementa VNC. Para "ver el escritorio del alumno" abre el
    portal de Guacamole dentro de una vista web, con la sesion ya iniciada por
    la API, asi que el telefono necesita alcanzar ese puerto directamente.

    A diferencia del 8000, aqui NO hay acceso anonimo: Guacamole exige sesion
    valida. Lo que si viaja en claro es esa sesion.

    TEMPORAL, por el mismo motivo que api_expuesta: en cuanto Nginx Proxy
    Manager publique Guacamole sobre el 443 con TLS, pon esto en false, pon
    guacamole_expuesto en false tambien en group_vars, y en la app cambia la
    direccion a https. No hay que recompilar nada.
  EOT
  type        = bool
  default     = true
}

##############################################################################
# Encendido bajo demanda, Session Manager y presupuesto
##############################################################################

variable "lambda_log_retencion_dias" {
  description = <<-EOT
    Dias que se guardan los logs de la Lambda. El grupo se declara en lugar de
    dejar que Lambda lo cree porque un grupo creado por Lambda queda con
    retencion infinita y sobrevive al terraform destroy.
  EOT
  type        = number
  default     = 14
}

variable "budget_email" {
  description = <<-EOT
    Correo al que llegan los avisos de gasto. Vacio = no se crea el
    presupuesto, para que el despliegue no falle en una cuenta donde todavia no
    se ha decidido a quien avisar.

    Va en secrets.auto.tfvars y no aqui: es un dato personal y este fichero se
    versiona.
  EOT
  type        = string
  default     = ""
}

variable "budget_limite_usd" {
  description = <<-EOT
    Tope mensual de referencia, en USD. No es un limite real: AWS Budgets solo
    avisa, no corta el gasto.

    25 USD cubre el escenario previsto con holgura: t3.small encendida todo el
    mes (~15), la IPv4 publica (~3.6) y el disco de 30 GB (~2.4) suman unos 21.
    Si se deja la m7i-flex.large encendida, el aviso del 80 % llega en cuestion
    de dias, que es justo lo que interesa saber.
  EOT
  type        = string
  default     = "25"
}
