##############################################################################
# Outputs
##############################################################################

output "vpc_id" {
  description = "ID de la VPC nueva demo-ar-vpc-1.1."
  value       = aws_vpc.demo_ar_vpc.id
}

output "vpc_ipv6_cidr_block" {
  description = "Prefijo IPv6 /56 asignado por AWS a la VPC nueva (distinto del original)."
  value       = aws_vpc.demo_ar_vpc.ipv6_cidr_block
}

output "subnet_id" {
  description = "ID de la subnet publica demo-ar-subnet-1.1."
  value       = aws_subnet.demo_ar_subnet_1.id
}

output "subnet_ipv6_cidr_block" {
  description = "Prefijo IPv6 /64 de la subnet."
  value       = aws_subnet.demo_ar_subnet_1.ipv6_cidr_block
}

output "internet_gateway_id" {
  description = "ID del Internet Gateway demo-ar-igw-1.1."
  value       = aws_internet_gateway.demo_ar_igw.id
}

output "route_table_id" {
  description = "ID de la route table publica demo-ar-rt-1.1."
  value       = aws_route_table.demo_ar_rt_public.id
}

output "security_group_id" {
  description = "ID del security group demo-ar-sg-1.1."
  value       = aws_security_group.demo_ar_sg.id
}

output "instance_id" {
  description = "ID de la instancia EC2 demo-ar-ec2-1.1."
  value       = aws_instance.demo_ar_ec2.id
}

output "instance_private_ip" {
  description = "IP privada de la instancia."
  value       = aws_instance.demo_ar_ec2.private_ip
}

output "instance_ipv6_address" {
  description = "IPv6 publica de la instancia."
  value       = try(aws_instance.demo_ar_ec2.ipv6_addresses[0], null)
}

output "instance_public_ip" {
  description = "IPv4 publica efimera actual. Cambia en cada ciclo stop/start."
  value       = aws_instance.demo_ar_ec2.public_ip
}

output "lab_fqdn" {
  description = <<-EOT
    Nombre publico mantenido por el rol Ansible dns_dinamico. El servicio de la
    instancia consulta IMDSv2 y corrige el registro A DNS-only de Cloudflare al
    arrancar y cada cinco minutos.
      Resolve-DnsName lab.aulasremotas.net -Server 8.8.8.8
  EOT
  value       = local.lab_fqdn
}

output "siguiente_paso" {
  description = "Que hacer justo despues del apply."
  value = join("\n", [
    "1. Primera instalacion: usa -e ansible_host=${aws_instance.demo_ar_ec2.public_ip} y ejecuta --tags dns",
    "2. Comprueba que Cloudflare resolvio: nslookup ${local.lab_fqdn} 8.8.8.8",
    "3. cd ansible && ansible-playbook site.yml",
    "4. Desde entonces el timer actualiza DNS tras cada stop/start",
  ])
}

output "ssh_command" {
  description = "Comando de conexion sugerido (requiere que tu IP publica actual este en admin_cidrs)."
  value = var.key_pair_name == null ? "Instancia creada sin key pair: no hay acceso SSH por clave." : (
    "ssh -i ~/.ssh/${var.key_pair_name}.pem ubuntu@${local.lab_fqdn}"
  )
}

output "api_url" {
  description = "URL base de la API de supervision que consume la app movil."
  value       = var.api_expuesta ? "http://${local.lab_fqdn}:8000" : "cerrada (api_expuesta = false)"
}

##############################################################################
# Encendido bajo demanda y acceso sin SSH
##############################################################################

output "lambda_encendido_url" {
  description = <<-EOT
    Function URL que enciende la instancia. Es lo que configura la aplicacion
    movil.

    No lleva token ni ningun otro secreto: la URL sola no abre nada. Quien
    decide es Supabase, con el JWT de la persona que pulsa el boton, validado
    dentro de la funcion (ver lambda_encendido.tf). Por eso la URL se puede
    publicar y configurar en el telefono sin repartir credenciales.
  EOT
  value       = aws_lambda_function_url.encender.function_url
}

output "session_manager_comando" {
  description = <<-EOT
    Acceso administrativo sin abrir el puerto 22. El agente de SSM ya viene en
    la AMI de Ubuntu; el perfil de instancia era lo que le faltaba para
    registrarse.

    Tarda un par de minutos en aparecer tras asociar el perfil. Comprobar con:
      aws ssm describe-instance-information --profile aula-remota
  EOT
  value       = "aws ssm start-session --target ${aws_instance.demo_ar_ec2.id} --profile aula-remota"
}

output "presupuesto" {
  description = "Estado del presupuesto de AWS Budgets."
  value = var.budget_email == "" ? (
    "sin crear: pon budget_email en secrets.auto.tfvars para activar los avisos"
  ) : "avisos al 50%, 80% y 100% previsto, con limite de ${var.budget_limite_usd} USD"
}
