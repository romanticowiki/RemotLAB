##############################################################################
# Route 53: DESACTIVADO
#
# Este despliegue usa Cloudflare, no Route 53.
#
# El codigo original hacia un data "aws_route53_zone" sobre una hosted zone
# que vive en OTRA cuenta de AWS. Un data source falla en "terraform plan" si
# no encuentra el recurso, asi que bastaba su presencia para bloquear todo el
# despliegue en una cuenta nueva.
#
# El nombre publico se declara en lab_fqdn. El rol Ansible dns_dinamico obtiene
# la IPv4 publica efimera con IMDSv2 y mantiene el registro A de Cloudflare en
# modo DNS-only al arrancar y cada cinco minutos.
#
# Para volver a Route 53: recupera este fichero del historial de git
#   git show HEAD:route53.tf > route53.tf
# y devuelve las variables domain_name / hostname / create_aaaa_record a
# variables.tf.
##############################################################################
