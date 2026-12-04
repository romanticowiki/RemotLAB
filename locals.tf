locals {
  prefix = "demo-ar"
  suffix = "1.1"

  # Los nombres de funcion de Lambda solo admiten [a-zA-Z0-9-_]: el punto
  # de "1.1" los invalida. El resto de servicios (IAM, CloudWatch Logs,
  # tags) si lo aceptan, asi que esta variante solo se usa donde hace falta.
  suffix_plano = replace("1.1", ".", "-")

  # Los labels de recurso de Terraform no admiten puntos, pero los tags "Name" si.
  # Ejemplo: local.name.vpc => "demo-ar-vpc-1.1"
  name = {
    vpc        = "${local.prefix}-vpc-${local.suffix}"
    subnet     = "${local.prefix}-subnet-${local.suffix}"
    igw        = "${local.prefix}-igw-${local.suffix}"
    rt         = "${local.prefix}-rt-${local.suffix}"
    rt_main    = "${local.prefix}-rt-main-${local.suffix}"
    nacl       = "${local.prefix}-nacl-${local.suffix}"
    sg         = "${local.prefix}-sg-${local.suffix}"
    sg_default = "${local.prefix}-sg-default-${local.suffix}"
    ec2        = "${local.prefix}-ec2-${local.suffix}"
  }

  # Nombre publico de la instancia. Lo mantiene el rol dns_dinamico en
  # Cloudflare porque la IPv4 publica cambia tras cada stop/start.
  lab_fqdn = var.lab_fqdn
}
