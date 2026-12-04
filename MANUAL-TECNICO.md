Vigente a 4 de diciembre de 2026; infraestructura con Cloudflare en modo DNS-only y EC2 t3.small. Alcance: manual técnico de Aula Remota (AR-77): arquitectura, operación, seguridad y recuperación. Documento generado por un agente y pendiente de revisión humana.

# Manual técnico de Aula Remota (AR-77)

Este manual reúne y enlaza lo que ya está escrito en el proyecto. No copia el código: cada apartado dice qué hace la pieza, dónde está y en qué estado real se encuentra. Cuando un dato cambie, se cambia en el fichero enlazado y este manual sigue valiendo.

## 0. Cómo leer este documento

### 0.1 Las cuatro palabras que no se mezclan

| Palabra | Qué significa aquí |
|---|---|
| Implementado | Está escrito en el repositorio. No dice nada de si corre en AWS. |
| Desplegado | Corre en la instancia o en la cuenta de AWS. Se cita la fuente y su fecha. |
| Verificado | Alguien ejecutó una prueba o un comando y se conserva el resultado. Se cita cuál. |
| Propuesto | Está escrito como propuesta o comentado y no se ha aplicado. |

Tampoco se mezclan estas parejas: meta y resultado medido; respaldo creado y restauración comprobada; documento generado y documento revisado.

### 0.2 Lo que este manual no pudo comprobar

El autor de este documento no tuvo acceso a la instancia ni a la cuenta de AWS, y tenía prohibido ejecutar Terraform, Ansible, AWS, Supabase remoto, adb, commit o push. Por eso:

- Todo lo "desplegado" viene de documentos y del estado local de Terraform, no de una consulta de hoy, **con una excepción**: el despliegue de la API y de Caddy del 4 de diciembre de 2026 (15:00 UTC, 09:00 en America/Mexico_City). Lo hizo Angel con autorización y lo comprobó el supervisor contra el servidor después de que se escribiera la primera versión de este manual; no lo comprobó el autor de este manual. En cada sitio se distingue entre **desplegado** (está en el servidor), **verificado en producción** (se comprobó allí, con la prueba que se cita) y **probado solo en local** (las suites). Detalle en el apartado 21.2.
- Lo comprobado hoy, 4 de diciembre de 2026, en esta máquina, es lo siguiente:
  - `python -m pytest tests -q` en `aulaRemota/ansible`: 253 pruebas pasan, 105 subpruebas pasan.
  - `python -m pytest -q` en `aulaRemota/lambda`: 72 pruebas pasan.
  - Los cuatro `python -I aulaRemota/ansible/tests/validar_*.py`: los cuatro terminan en OK (`validar_guacamole_rbac`, `validar_optimizacion`, `validar_dns_dinamico`, `validar_api_congelacion`).
  - Las líneas de ejemplo del apartado 12.3, generadas ejecutando `registrar_evento` de `api.py`.
- Las suites de Flutter, Supabase SQL, Terraform y la landing se citan como las ejecutó el supervisor (`cierre/VERIFICACIONES-DEL-SUPERVISOR.md`), no como las ejecutó el autor de este manual.
- Se citan como "informe de la ronda 1" y "verificaciones del supervisor" dos documentos de trabajo del cierre. Viven en `cierre/INFORME-RONDA-1-IMPLEMENTACION.md` y `cierre/VERIFICACIONES-DEL-SUPERVISOR.md`, junto a un `cierre/LEEME.md` que explica cómo leerlos y advierte de que el primero recoge lo que los agentes declararon, no lo que está comprobado.
- La lista completa de lo que quedó sin respaldo está en el apartado 24.

## 1. Arquitectura

```
                       Internet
   Teléfono (app Flutter)      Navegador del alumno
        |    |                         |
        |    | JWT Supabase            | HTTPS 443
        |    v                         v
        |  Lambda "encender"      Cloudflare (solo DNS, sin proxy)
        |  (Function URL)               |  lab.aulasremotas.net -> IPv4 efímera de la EC2
        |    |                          v
        |    | start/stop/reboot   +----------------------------- EC2 t3.small, Ubuntu 22.04 -----+
        |    v                     |  Caddy (contenedor, 80/443)                                 |
        |   EC2 API  <-------------+    /api/*  -> API Python, puerto 8000 del host     |
        |                          |    resto   -> guacamole_web:8080                            |
        |  Supabase Auth           |  Guacamole + guacd + MariaDB (contenedores)                 |
        +--(identidad, mi_sesion)  |  TigerVNC + XFCE + GNS3 por usuario Linux (en el host)      |
                                   |  timers systemd: apagado (5 min) y DNS dinámico (5 min)     |
                                   +--------------------------- volumen EBS 30 GB gp3 cifrado ---+
```

Tres ideas que ordenan todo:

1. La instancia no está encendida todo el día. Por eso el encendido no puede depender de la propia instancia: lo hace una Lambda que vive fuera (apartado 15.6).
2. La identidad del administrador de la app vive en Supabase, no en la instancia, para que se pueda entrar con la instancia apagada. Detalle en `ARQUITECTURA-SUPABASE.md` y `supabase/docs/arquitectura.md`.
3. Cada alumno tiene su usuario Linux, su display VNC y su GNS3 con rangos de puertos propios. La fuente de verdad del mapeo es `usuarios_lab` en `aulaRemota/ansible/inventory/group_vars/lab/main.yml`.

Estado: implementado y desplegado el 25 de noviembre (`aulaRemota/REPORTE-DESPLIEGUE.md`, apartados 2 y 3), con cambios posteriores en la instancia que se indican donde cuentan. Hoy el laboratorio tiene dos usuarios: `alumno1` y `maestro1`.

## 2. Componentes y tecnologías

| Componente | Qué es | Dónde está en el código |
|---|---|---|
| EC2 | Una instancia `t3.small`, Ubuntu 22.04, AMI fijada | `aulaRemota/ec2.tf`, `terraform.tfvars` |
| EBS | Volumen raíz de 30 GB gp3, `encrypted = true` | `aulaRemota/ec2.tf` líneas 49-60 |
| Lambda de encendido | Python 3.13, Function URL, concurrencia reservada 2 | `aulaRemota/lambda_encendido.tf`, `aulaRemota/lambda/encender.py` |
| IAM | Rol de la Lambda (política en línea) y rol de la instancia para Session Manager | `lambda_encendido.tf` 55-104, `ssm.tf` |
| Terraform | Red, EC2, grupos de seguridad, Lambda, presupuesto, SSM, política de snapshots (sin aplicar) | `aulaRemota/*.tf` |
| Ansible | Configura el sistema dentro de la EC2, once roles | `aulaRemota/ansible/site.yml`, `roles/` |
| Docker Compose | Guacamole, guacd, MariaDB y Caddy (NPM queda definido como respaldo) | `roles/docker_stack/templates/docker-compose.yml.j2` |
| Caddy | Proxy inverso con HTTPS automático | `roles/caddy/templates/Caddyfile.j2` |
| Apache Guacamole | Portal web; traduce VNC a HTML5 | imágenes fijadas por digest en `inventory/group_vars/lab/main.yml` |
| MariaDB | Usuarios, grupos y permisos de Guacamole | `roles/docker_stack/templates/mariadb-aularemota.cnf.j2` |
| GNS3 | Simulador de redes, una instancia por usuario | `roles/gns3/` |
| TigerVNC y XFCE | Escritorio por usuario | `roles/base/`, `roles/vnc/` |
| API de supervisión | Python con solo biblioteca estándar, servicio systemd | `roles/api/files/api.py` (2856 líneas el 4 de diciembre) |
| Supabase | Auth (JWT ES256), PostgreSQL con RLS y RBAC | `supabase/` |
| App móvil | Flutter, Android | `app_movil/` |
| Cloudflare | DNS en modo DNS-only | `roles/dns_dinamico/` |

Versiones relevantes que están escritas en el repositorio: Terraform 1.9.8 en el pipeline (`aulaRemota/.github/workflows/validar.yml`), Python 3.13 en la Lambda (`lambda_encendido.tf`), GNS3 rama 2.2 (`gns3_version` en `main.yml`), Flutter con SDK Dart `^3.9.2` y `supabase_flutter ^2.18.3` (`app_movil/pubspec.yaml`), MariaDB 10.5 por digest, que el propio `main.yml` marca como fuera de soporte.

## 3. Infraestructura AWS

Región `us-east-1`, zona `us-east-1a`, VPC `10.0.77.0/24`, subred `10.0.77.0/26`, IP privada fija `10.0.77.58` (`aulaRemota/terraform.tfvars`). La IP privada importa: las conexiones VNC de Guacamole se siembran apuntando a ella.

### 3.1 EC2 y EBS

- Tipo en el código y en el estado local de Terraform: `t3.small`, AMI `ami-012cadcb0ec2f554f` fijada a propósito. Un `apply` el 29 de noviembre recreó la instancia por deriva de la AMI y se perdió el laboratorio (`LEEME-PRIMERO-AR77.md` §8.2). Antes de cualquier `apply`, si el plan menciona `aws_instance` o `aws_ebs_volume`, se detiene todo.
- Arranque de la instancia (`i-057eec65dcb72f3b1`): el **30 de noviembre de 2026 a las 02:56 UTC**, con 4 días de uptime al desplegar el 4 de diciembre. Lo comprobó el supervisor con `describe-instances`. Esto cierra una contradicción de los documentos: la afirmación de que la instancia "lleva encendida desde el 25 de noviembre" era falsa; la fecha encaja con la recreación del 29 de noviembre. Tipo `t3.small`, IP pública `3.237.188.85` (cambia en cada arranque) y AMI `ami-012cadcb0ec2f554f`, comprobados en la misma consulta.
- Subir a `m7i-flex.large` para la demostración estaba previsto y no se hizo (`aulaRemota/DESPLIEGUE.md`, sección "Costo").
- IMDSv2 obligatorio (`http_tokens = "required"`, `ec2.tf` línea 65).
- No hay IP elástica. Lo confirman el estado local de Terraform (no contiene ningún `aws_eip`), `DESPLIEGUE.md` (título) y `LEEME-PRIMERO-AR77.md` §4.2. La IPv4 cambia en cada arranque y por eso existe el DNS dinámico (apartado 10).
- EBS cifrado. Evidencia: `ec2.tf` línea 52 (`encrypted = true`), el estado local de Terraform (`encrypted` verdadero en el bloque `root_block_device`) y la fila 2 de `REPORTE-DESPLIEGUE.md` apartado 3 (`Encrypted: true`, 25 de noviembre). No se comprobó qué clave KMS usa; `snapshots.tf` línea 30 lo declara "no comprobado".
- `delete_on_termination = true`: el volumen desaparece con la instancia. Todo el laboratorio vive en ese volumen (apartado 20).

### 3.2 Red y grupo de seguridad

| Puerto | Estado | Fuente |
|---|---|---|
| 22 | solo las tres redes `/24` de `admin_cidrs` (etiquetas `casa`, `biblioteca`, `datos`) | `security_groups.tf`, `terraform.tfvars` |
| 80 y 443 | públicos, IPv4 e IPv6 (el 80 es obligatorio para la validación ACME) | `security_groups.tf` |
| 81 | regla retirada del código (NUB-08); en AWS siguen tres reglas hasta el próximo `apply`. El plan debe decir tres a destruir y nada más | `security_groups.tf` líneas 96-107, `DESPLIEGUE.md` "Puertos abiertos". El estado local aún lista `demo_ar_port81_admin_v4` con 3 instancias |
| 8000 y 8080 | cerrados: `api_expuesta = false`, `guacamole_expuesto = false` | `terraform.tfvars` |

El 22 se puede cerrar del todo porque Session Manager responde (apartado 17.2). Hoy no está cerrado. Redes de la escuela que bloquean el 22 de salida existen (`REPORTE-DESPLIEGUE.md` apartado 2).

### 3.3 Lambda de encendido y su política IAM

- Código: `aulaRemota/lambda/encender.py` (autorización en `autorizacion_supabase.py`, que existe en dos copias idénticas: la canónica en `lambda/` y la que despliega el rol `api`; una prueba comprueba que no se separen).
- Política IAM: `aulaRemota/lambda_encendido.tf` líneas 64-98 (documento) y 100-104 (adjunto al rol), comentada sentencia por sentencia. Tres sentencias: controlar (`StartInstances`, `StopInstances`, `RebootInstances`) acotada al ARN de esta instancia; `ec2:DescribeInstances` sobre `*`, porque IAM no permite acotarlo; y escritura de logs acotada a su propio grupo.
- Estado desplegado, con una discrepancia que hay que leer:
  - El estado local de Terraform (`terraform.tfstate`, modificado el 4 de diciembre a las 03:39) registra la política con Start, Stop y Reboot, igual que el código.
  - La comprobación directa en AWS que consta en documentos (`LEEME-PRIMERO-AR77.md` §7.5 del 3 de diciembre y `ARQUITECTURA-SUPABASE.md` §2) decía que solo tenía Start, y el plan del §13 de ese documento preveía el cambio.
  - `INFORME-SEGURIDAD-SUPABASE.md` §4 bis registra que se aplicó la política y que se consultó después con la API de AWS: concede arrancar, parar y reiniciar solo sobre `instance/i-057eec65dcb72f3b1`. El alcance es solo esa sentencia de control de EC2 y su ARN; las otras dos sentencias no se detallan allí. `ARQUITECTURA-SUPABASE.md` §13 no lo registra: es la fotografía previa al `apply`. Este manual no repitió la consulta.
- Function URL: `authorization_type = "NONE"`, CORS `*` solo POST. Es deliberado y está explicado en `lambda_encendido.tf` (sección "AUTHORIZATION_TYPE = NONE, EXPLICADO"): la puerta es el JWT de Supabase y el permiso, comprobados en el código, no CORS. Concurrencia reservada 2, registrada en el estado local.
- Orden de las compuertas (método, configuración, forma del JWT, Supabase, EC2): docstring de `encender.py`. Límite honesto escrito allí: con reserva 2, alguien con una cadena con forma de JWT puede estorbar el botón de encender sin lograr ejecutar nada.
- Propuesto, sin aplicar (NUB-07): subir la reserva a 10 y una alarma sobre `Throttles` con un tema SNS, comentadas al final de `lambda_encendido.tf`. Antes hay que consultar la cuota de la cuenta con `aws lambda get-account-settings`; no se ha consultado.
- Pruebas: `aulaRemota/lambda/test_encender.py`, 72 pasan hoy. Clases relevantes: `PermisosTest`, `MetodoHttpTest`, `RechazoAntesDeConsumirTrabajoTest`.

### 3.4 Presupuesto, Session Manager y registros

- Presupuesto `demo-ar-mensual-1.1`, 25 USD al mes, avisos por correo al 50 % y 80 % del gasto real y al 100 % de la previsión (`aulaRemota/budgets.tf`; el estado local lo confirma). Es un aviso, no un tope.
- Session Manager: `aulaRemota/ssm.tf` (rol de instancia con la política gestionada `AmazonSSMManagedInstanceCore` y perfil asociado a la instancia). Estado: agente en línea, versión 3.3.4793.0, según `ARQUITECTURA-SUPABASE.md` §13 del 4 de diciembre (comprobación por AWS). El rol `base` asegura que el agente corre (`ssm_activo` en `roles/base/defaults/main.yml`).
- CloudWatch: solo el grupo de logs de la Lambda (`aws_cloudwatch_log_group.lambda_encendido`). No hay panel ni Grafana (apartado 16).

## 4. Terraform

- Ficheros por tema: `vpc.tf`, `subnets.tf`, `internet_gateway.tf`, `route_tables.tf`, `network_acls.tf`, `security_groups.tf`, `ec2.tf`, `ami.tf`, `lambda_encendido.tf`, `budgets.tf`, `ssm.tf`, `snapshots.tf`, `variables.tf`, `outputs.tf`. `route53.tf` está desactivado (solo un comentario).
- Estado: local (`aulaRemota/terraform.tfstate`). El bloque de backend remoto está comentado en `versions.tf`. El estado solo existe en este disco (NUB-02, abierto).
- Variables no secretas en `terraform.tfvars`; secretos en `secrets.auto.tfvars` (nombrado, no leído, no versionado).
- Validación: `terraform validate` da `Success! The configuration is valid.` y `terraform fmt -check -recursive` sin diferencias, ejecutados por el supervisor el 4 de diciembre. Este manual no los repitió.
- Procedimiento seguro antes de aplicar (de `LEEME-PRIMERO-AR77.md` §7.5 y `AUTORIZACIONES-PENDIENTES.md`): `terraform plan` con el perfil `aula-remota`; el plan no debe contener `aws_instance` ni `aws_ebs_volume`; el `apply` lo autoriza Angel.
- Pendiente de aplicar, nada aplicado por este trabajo: cerrar el 81 (tres a destruir) y la política de snapshots (`snapshots.tf`, tres a crear). Ver `ENTREGA.md` apartado 6.

## 5. Ansible

- Playbook: `aulaRemota/ansible/site.yml`. Roles y orden: `base`, `dns_dinamico`, `tuning_host`, `usuarios`, `compartido`, `gns3`, `vnc`, `docker_stack`, `caddy`, `api`, `apagado` (`ENTREGA.md` apartado 4 lo lista; `gns3` va antes que `vnc` a propósito, explicado en la cabecera de `site.yml`).
- Etiquetas para despliegues parciales: cabecera de `site.yml`.
- Inventario: `inventory/hosts.yml` (por nombre DNS), `inventory/group_vars/lab/main.yml` (variables, digests de imágenes, `usuarios_lab`), `secrets.example.yml` (plantilla) y `secrets.yml` (real, no versionado, no leído para este manual; sus claves de primer nivel son `mysql_root_password`, `mysql_user_password`, `pw_linux`, `salt_linux`, `pw_vnc`, `pw_gns3`, `api_token`, `cloudflare_api_token`, `guac_supervisor_password`, `pw_guac`).
- Trampa que ya costó un despliegue en vacío: desde WSL sobre `/mnt/c` Ansible ignora `ansible.cfg` en silencio. Hay que exportar `ANSIBLE_CONFIG` y leer el `PLAY RECAP` (`LEEME-PRIMERO-AR77.md` §8.1).
- Pruebas locales: `aulaRemota/ansible/tests/` (253 pasan hoy con pytest).
- Estado: `site.yml` completo terminó con `ok=140 changed=0 failed=0` el 25 de noviembre (`REPORTE-DESPLIEGUE.md` fila 44) y un despliegue del 2 de diciembre con `ok=56 changed=6 failed=0` (`LEEME-PRIMERO-AR77.md` §6.2). El 4 de diciembre a las 15:00 UTC se desplegó `ansible-playbook site.yml --tags api,caddy` con resultado `ok=39  changed=7  unreachable=0  failed=0` y código de salida 0 (salida completa en `cierre/salida-despliegue-2026-12-04.txt`; procedimiento en el apartado 21.2). Quedó **desplegada** la API (`api.py`, `autorizacion_supabase.py`, fichero de entorno, rotación del registro de eventos), el Caddyfile y la tarea de comprobación del token. **No** se desplegó el resto del Grupo 4: ni la migración 09 de Supabase ni el `terraform apply` que cierra el puerto 81.

## 6. Docker y redes

Estado: implementado y desplegado (`REPORTE-DESPLIEGUE.md` fila 10: `caddy`, `guacamole_web`, `guacamole_db`, `guacd`). Este diagrama sale de `docker-compose.yml.j2`.

```
 host (EC2)                                  red "frontal" (bridge)        red "interna" (bridge)
 ----------                                  ----------------------        ----------------------
 80/443 publicados ------------------------> caddy ----------+
 127.0.0.1:8080 (solo loopback) -----------> guacamole_web --+--------------> guacamole_web
 API Python :8000 <-- host.docker.internal --- caddy                          guacd
   (host-gateway)                                                             guacamole_db (MariaDB)
 VNC 5902/5903 en la IP privada <-- guacd (sale por la red interna)
```

- Solo `guacamole_web` está en las dos redes. `guacd` y `guacamole_db` están únicamente en `interna` y no publican puerto en el host. Caddy solo está en `frontal`.
- La red `interna` no usa `internal: true` porque `guacd` necesita llegar a los VNC que escuchan en la IP privada del host. La separación es por pertenencia.
- Imágenes fijadas por digest. Registro de contenedores: `json-file`, 10 MB y 3 ficheros.
- `BAN_ENABLED: "true"` activa `guacamole-auth-ban`. `REMOTE_IP_VALVE_ENABLED: "true"` se activa solo con Caddy. Esa válvula de Tomcat recorre `X-Forwarded-For` de derecha a izquierda y se queda con la IP pública que Caddy añadió, así que el bloqueo por IP de Guacamole ve al cliente real. Lo leyó el supervisor en el compose; no se probó contra la instancia.
- Subred de `frontal`: el compose no la fija. Docker elige del rango por defecto. La API confía en `X-Forwarded-For` solo si quien conecta es loopback o está en `172.16.0.0/12`, o en lo que declare `AR_PROXY_CONFIABLE` (`api.py`, funciones `_redes_proxy_confiables` línea 822 y `_peer_confiable` línea 836). Tras el despliegue del 4 de diciembre el supervisor comprobó en la instancia que la red real de Caddy es `portal-guacamole_frontal`, `172.20.0.0/16`, y que el contenedor de Caddy tiene la IP `172.20.0.2`, dentro de `172.16.0.0/12` (valor de `AR_PROXY_CONFIABLE` en el fichero de entorno). Por tanto la API confía en la cabecera que le manda Caddy y el límite de intentos no cuenta a todos contra la misma IP. Sigue sin fijarse la subred en el compose: Docker la elige, y si un día cayera fuera de ese rango, todos los intentos contarían contra la IP de Caddy. Lo ideal sigue siendo fijarla y declararla en el inventario (`api_proxy_confiable`).
- El nombre de la red: el comentario de `roles/api/templates/api.env.j2` decía `aula-remota_frontal`, y era incorrecto. El compose no define `name:` ni el despliegue pasa `project_name`, así que Compose nombra el proyecto con el directorio de `compose_dir` (`/home/ubuntu/portal-guacamole`, en `inventory/group_vars/lab/main.yml:48`) y la red es **`portal-guacamole_frontal`**. El comentario se corrigió el 4 de diciembre, y el nombre `portal-guacamole_frontal` quedó confirmado en la instancia por el supervisor tras el despliegue.
- NPM sigue definido (perfil `npm`) con sus datos para volver atrás. Para volver, `proxy_activo: npm` y `--tags docker,api` (`aulaRemota/ansible/README.md`, sección "Cambio de NPM a Caddy").

## 7. Caddy

Guía de configuración. Plantilla: `aulaRemota/ansible/roles/caddy/templates/Caddyfile.j2`; variables: `roles/caddy/defaults/main.yml` y `proxy_activo`, `caddy_acme_staging`, `lab_fqdn` en `inventory/group_vars/lab/main.yml`.

- Un solo sitio, `lab_fqdn`, con `encode gzip`.
- `/api/*` va a `host.docker.internal:8000` con `header_up X-Forwarded-For {http.request.remote.host}`. Esa línea es un refuerzo, no el arreglo de un agujero: medido el 4 de diciembre con la imagen exacta del inventario, Caddy sustituye `X-Forwarded-For` por la IP que ve tanto con la línea como sin ella, así que lo que escriba el cliente no llega a la API (`cierre/EVIDENCIA-CADDY-XFF.md`). Además, a la API no se llega sin pasar por Caddy: las reglas del 8000 y del 8080 llevan `count = var.api_expuesta ? 1 : 0` y no están en `terraform.tfstate`. La línea vale porque no depende de la versión de Caddy. Funciona porque Cloudflare está en DNS-only: la IP que Caddy ve (`remote.host`) es la del cliente, no la de Cloudflare. **Desplegado el 4 de diciembre**: el Caddyfile del servidor lleva esa línea en su línea 23 (lo comprobó el supervisor). Y **medido en producción**, con el alcance exacto: se mandó a `https://lab.aulasremotas.net/api/v1/sesion` una petición con `X-Forwarded-For: 203.0.113.99` falsificada y un usuario inexistente (`prueba-xff-no-existe`); respondió 401 y la auditoría del servidor registró `"objetivo":"api:sesion desde (IP publica del cliente, omitida)"`, la IP real de quien la mandó, no la falsificada. Eso es **una** cosa: que por el camino real una cabecera falsificada acaba anotada como la IP real. La otra mitad del mecanismo, que la API ignore la cabecera de un peer que no sea Caddy (`_peer_confiable`), sigue probada **solo en local**, y no se puede ejercitar en producción porque no hay camino hasta la API que no pase por Caddy. Antes todo esto solo estaba medido en local con la misma imagen. Sigue siendo cierto que **el agujero nunca existió**: lo desplegado es refuerzo. Además la respuesta trae `Via: 1.0 Caddy` y ninguna cabecera de Cloudflare, lo que confirma el modo DNS-only.
- `/` redirige con 302 a `/guacamole/` (con el matcher `*` explicado en el comentario del fichero).
- Todo lo demás va a `guacamole_web:8080`.
- La tarea "Validar el Caddyfile antes del cambio de proxy" y "Validar Caddy dentro del contenedor activo" están en `roles/caddy/tasks/main.yml`.
- Certificado: `caddy_acme_staging: false` en el inventario, así que emite con la CA de producción. El 25 de noviembre quedó emitido por Let's Encrypt, válido hasta el 23 de febrero de 2027 (`REPORTE-DESPLIEGUE.md`, sección "Certificado TLS"). Caddy lo renueva solo; no se ha comprobado la renovación.
- Cambio de la plantilla de hoy (API-02): el `header_up` está en el código y en la prueba `IpClienteTest` (ocho pruebas, probado en local), y desde el 4 de diciembre está desplegado y medido en producción con la cabecera falsificada (ver arriba). Es un refuerzo, no el cierre de una vulnerabilidad.
- Despliegue del 4 de diciembre: solo se recreó el contenedor `caddy`; `guacamole_web`, `guacamole_db` y `guacd` siguen con 4 días de vida. El certificado no se tocó: sigue el de Let's Encrypt del 25 de noviembre, válido hasta el 23 de febrero de 2027, y no se gastó ninguna emisión. El rol `caddy` no exigió el respaldo de NPM porque `nginx_proxy` no existe en el servidor.

## 8. Guacamole, MariaDB, GNS3, XFCE y límites de systemd

### 8.1 Guacamole y MariaDB

- Esquema oficial generado con `initdb.sh` y conexiones sembradas desde `usuarios_lab` por `02-conexiones.sql.j2`. MariaDB solo ejecuta ese fichero con el directorio de datos vacío.
- Grupos, usuarios y permisos: `03-roles-permisos.sql.j2`, idempotente, se aplica en cada ejecución. Grupos `administradores`, `maestros`, `alumnos`. Cada alumno ve solo su conexión; los maestros ven las conexiones "(observar)", de solo lectura; los administradores controlan todas. Validación: `tests/validar_guacamole_rbac.py` da OK hoy.
- Ajuste de MariaDB: `innodb_buffer_pool_size=64M`, `performance_schema=OFF`, `max_connections=30` (`REPORTE-DESPLIEGUE.md` fila 21, 25 de noviembre).
- Guacamole: `mem_limit` 384 MB y JVM `-Xms128m -Xmx256m -XX:MaxMetaspaceSize=128m -XX:+UseSerialGC` (`roles/docker_stack/defaults/main.yml`).

### 8.2 GNS3, VNC y XFCE

- `roles/gns3`: PPA, grupos del kernel, configuración por usuario con autenticación propia (`auth = True` verificado el 25 de noviembre, filas 30-31).
- `roles/vnc`: unidad `vncserver-<usuario>.service` con `-depth 16` y `-AlwaysShared=1` (necesario para observar), compositor de XFCE desactivado y regla polkit de colord.
- Contraseña VNC: máximo 8 caracteres útiles (`LEEME-PRIMERO-AR77.md` §8.5).

### 8.3 Límites de systemd aplicados

| Unidad | Límite | Dónde se define |
|---|---|---|
| `vncserver-<usuario>.service` | `MemoryHigh=320M`, `CPUQuota=60%`, `TasksMax=512` | `roles/vnc/defaults/main.yml`, `vncserver.service.j2` líneas 32-34 |
| `aula-remota-api.service` | `MemoryMax=96M`, `NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, `UMask=0027`, `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX`, escritura solo en los directorios de eventos y avisos | `roles/api/templates/aula-remota-api.service.j2` |
| `aula-remota-dns.service` | endurecimiento amplio (`ProtectSystem=strict`, `MemoryDenyWriteExecute`, etc.) | `roles/dns_dinamico/templates/aula-remota-dns.service.j2` |
| `aula-remota-apagado.service` | `ProtectHome`, `PrivateTmp`, `NoNewPrivileges` | `roles/apagado/templates/aula-remota-apagado.service.j2` |

`MemoryHigh` presiona y estrangula sin matar la sesión; `MemoryMax` mata. El valor `MemoryMax=96M` de la API no se midió bajo carga: no hay medición (informe de la ronda 1, API-04).

Medición antes y después de cada ajuste: sin evidencia en este manual. `LEEME-PRIMERO-AR77.md` §7.7 dice que no hay números. El apartado 5.1 de `REPORTE-DESPLIEGUE.md` lista los ajustes como aplicados y la fila 16 da 850 MiB usados de 1.9 GiB con todo arriba; eso es una lectura puntual, no un antes y después.

### 8.4 Hardening del sistema

`hidepid=invisible` (fila 40-41 del apartado 3 del reporte: `alumno1` ve 0 procesos de `maestro1`), sshd sin root ni contraseña con `MaxAuthTries 3` (fila 42), BBR con `fq`, zswap con prueba en caliente que no persiste mientras `zswap_persistente: false`. Valores: `roles/base/defaults/main.yml` y `roles/tuning_host/defaults/main.yml`.

## 9. Cloudflare, DNS y HTTPS

- Cloudflare está en modo DNS-only. En el código: `"proxied": False` en `aulaRemota/ansible/roles/dns_dinamico/files/actualizar_dns_cloudflare.py` línea 129, y la comprobación de la línea 136 trata un registro proxied como no conforme.
- Consecuencias: el navegador resuelve a la IPv4 de la EC2, no a un rango de Cloudflare; Caddy emite su certificado directamente (HTTP-01 por el 80); y Caddy ve la IP real del cliente, lo que hace que la corrección de `X-Forwarded-For` y el bloqueo por IP funcionen. Si alguien activara el proxy naranja de Cloudflare, esas dos cosas dejarían de ser ciertas.
- Funcionamiento: `aula-remota-dns.timer` (arranque a los 30 s y cada 5 minutos). El script pide la IPv4 pública por IMDSv2 con reintentos y crea o actualiza el registro A de `lab.aulasremotas.net` con TTL 60. No usa servicios externos para descubrir la IP. El token de Cloudflare llega por `/etc/aula-remota/cloudflare-dns.env` con modo 0600 y no se escribe en logs.
- Verificado: `validar_dns_dinamico.py` y `test_dns_dinamico.py` pasan hoy. En vivo: fila 5 del apartado 3 del reporte (25 de noviembre, "Cloudflare no hace proxy") y `LEEME-PRIMERO-AR77.md` §4.2 (resolvía a una IPv4 el 3 de diciembre). No se consultó el DNS hoy.
- Zona `aulasremotas.net`: el apex y `www` apuntan a Vercel y no se tocan.
- Tras cada arranque la IP cambia y el DNS tarda hasta unos 5 minutos en corregirse; mientras tanto se entra por la IP que muestre la consola (`ENTREGA.md` apartado 4, paso 6).

## 10. La API de supervisión

Código: `aulaRemota/ansible/roles/api/files/api.py`. Servicio `aula-remota-api` en el host, Python 3 del sistema, sin dependencias de terceros salvo PyJWT por apt para los JWT. Configuración en `/etc/aula-remota-api.env` (modo 0600, plantilla `api.env.j2`).

### 10.1 Tres vías de identidad y qué alcanza cada una

La función única es `identidad_token` (`api.py` línea 784). Se evalúa en este orden: token estático, forma de JWT, token de sesión.

| Vía | Cómo se obtiene | Qué es | Qué alcanza |
|---|---|---|---|
| Token estático de servicio | `AR_API_TOKEN` en el entorno del servicio; lo usa el despliegue de Ansible | Identidad `servicio-despliegue`, sin usuario real | Solo `infraestructura.consultar` y `despliegue.comprobar` (`PERMISOS_SERVICIO`, línea 100). No es administrador. |
| Sesión de Guacamole | `POST /api/v1/sesion` con usuario y contraseña de Guacamole; devuelve un token opaco, 12 h de vigencia, en memoria | Rol `alumno` o `maestro`. Pertenecer a `administradores` da `maestro`, nunca `admin` (`_rol_desde_grupos`, línea 558) | Lo que dice `PERMISOS_SESION` (línea 959), negando por defecto |
| JWT de Supabase | Inicio de sesión en Supabase Auth; ES256 verificado en local con el JWKS público y autorizado en vivo con `rpc/mi_sesion` | Persona con perfil, rol y permisos de Supabase | Los permisos que devuelva `mi_sesion` (12 para el rol `admin`) |

Notas de comportamiento, todas leídas en `api.py` y cubiertas por pruebas que pasan hoy:

- JWT: algoritmo fijado a ES256 en `autorizacion_supabase.py` (`ALGORITMOS`); el `alg` del token no se lee. Hace falta además `app.acceder`. Cache de 15 s para lecturas (`JWT_CACHE_TTL_SEG`); los cinco POST y `GET /api/v1/escritorio` (las seis rutas de `RUTAS_SENSIBLES`, ver abajo) consultan siempre en vivo; `GET /api/v1/estado` no, usa la caché. Esa revalidación está **desplegada** desde el 4 de diciembre (`RUTAS_SENSIBLES` está presente en el `api.py` del servidor, comprobado por el supervisor); su comportamiento se probó solo en local, no se ejercitó contra producción. Si Supabase no responde se rechaza con 503, nunca se permite.
- Sesión de Guacamole: las cuentas se revalidan contra MariaDB en cada petición a una **ruta sensible**, y en el resto de lecturas como mucho una vez por minuto (`SESION_REVALIDAR_SEG`). Una cuenta deshabilitada recibe 403 con motivo `cuenta_deshabilitada` y el token se invalida. Cada petición sensible cuesta una consulta a MariaDB por `docker exec` (cambio de hoy, API-01, desplegado el 4 de diciembre y probado solo en local).
- `RUTAS_SENSIBLES` es una **lista explícita** de seis rutas: los cinco POST (`expulsar`, `readmitir`, `congelar`, `descongelar`, `avisos/reconocer`) y **`GET /api/v1/escritorio`**. Esa última entró al cerrar, y es la importante: es la que entrega la URL de acceso a un escritorio, así que antes un alumno expulsado seguía recibiéndola hasta un minuto después. Antes la lista se deducía del método (`k[0] == "POST"`) y ninguna ruta GET revalidaba. `/api/v1/actividad` y `/api/v1/estado` se dejaron fuera a propósito, razonado en un comentario sobre la constante: solo leen y no entregan nada que siga valiendo tras una expulsión. Una ruta nueva no entra ni sale sola; hay que escribirla.
- Token estático: ya no es administrador y eso está desplegado (dos permisos; `/actividad` da 403, `INFORME-SEGURIDAD-SUPABASE.md` §4 bis). El cambio de hoy (API-06), que sustituye `escritorios.observar` por `despliegue.comprobar` y deja una línea `observar` rechazada en el 403 del servicio en `/api/v1/escritorio`, está **desplegado y verificado en producción**: la auditoría del servidor tiene la línea `{"ts":"2026-12-04T15:00:53Z","quien":"servicio-despliegue","accion":"observar","objetivo":"PC-Alumno-1","resultado":"rechazado","motivo":"sin_permiso"}`, escrita por la propia comprobación del despliegue: el token de servicio intentó observar un escritorio y se le rechazó por falta de permiso.
- Las sesiones de la API viven en un diccionario en memoria: cada reinicio del servicio las cierra, y desplegar con Ansible reinicia el servicio. El despliegue del 4 de diciembre lo hizo sin afectar a nadie: no había sesiones VNC ni usuarios conectados. Con clase en curso, los profesores habrían tenido que volver a entrar en la app.
- Techo de coste de `GET /api/v1/estado` (`ESTADO_PLAZO_SEG`): desplegado el 4 de diciembre (símbolo presente en el servidor); probado solo en local.

### 10.2 Matriz endpoint, identidad y permiso

Sale de `PERMISO_RUTA` (línea 898), `PERMISOS_SERVICIO`, `PERMISOS_SESION` (línea 959) y `tiene_permiso` (línea 966), tal como están hoy. Las celdas dicen si esa identidad pasa. Un "sí" en alumno para `/escritorio` está limitado a su propia conexión por `puede_abrir_escritorio`.

| Endpoint | Permiso exigido | Servicio (token estático) | Alumno (sesión) | Maestro (sesión) | JWT con permiso |
|---|---|:---:|:---:|:---:|:---:|
| `GET /api/v1/salud`, `/salud` | ninguno | sí | sí | sí | sí |
| `POST /api/v1/sesion` | ninguno (credenciales de Guacamole) | n/a | n/a | n/a | n/a |
| `GET /`, `/api/v1/estado`, `/recursos`, `/servicios`, `/sesiones`, `/alertas`, `/avisos` | `infraestructura.consultar` | sí | sí | sí | sí |
| `GET /api/v1/actividad` | `auditoria.consultar` | no | no | sí | sí |
| `GET /api/v1/escritorio?conexion=` | `escritorios.observar` | no | sí, solo su conexión | sí, cualquiera | sí |
| `GET /api/v1/comprobar-escritorio?conexion=` | `despliegue.comprobar` | sí | no | no | no |
| `POST /api/v1/expulsar` | `sesiones.expulsar` | no | no | sí | sí |
| `POST /api/v1/readmitir` | `sesiones.readmitir` | no | no | sí | sí |
| `POST /api/v1/congelar` | `sesiones.congelar` | no | no | sí | sí |
| `POST /api/v1/descongelar` | `sesiones.descongelar` | no | no | sí | sí |
| `POST /api/v1/avisos/reconocer` | `avisos.reconocer` | no | no | sí | sí |
| Cualquier otro `POST` (ruta inexistente) | sin permiso; solo una sesión de maestro llega al 404 (`puede_controlar`) | 403 | 403 | 404 | 403 |

Dos precisiones que la tabla no deja ver:

- "JWT con permiso" significa que la persona tiene ese permiso en `mi_sesion`. El único rol que existe hoy en Supabase es `admin` y tiene los doce. El permiso `despliegue.comprobar` no está en el catálogo de Supabase, así que ningún JWT lo tiene.
- La última fila sale de `_autenticar` (línea 2540) y de `puede_controlar`: esta función solo acepta sesiones de Guacamole con rol maestro o admin. Un JWT o el token de servicio que haga POST a una ruta que no existe recibe 403; un maestro de sesión llega al 404.

Pruebas: `test_api_supabase.py`, clases `RutasPorPermisoTest`, `RolesYTokenEstaticoTest`, `PermisosDeSesionTest`, `RevalidacionDeSesionTest`; `test_api_coste_y_campos.py`, clase `TokenDeServicioTest`. 253 pasan hoy en total.

### 10.3 Límite de intentos de acceso

`POST /api/v1/sesion` bloquea tras cinco fallos de la pareja (IP, usuario) en cinco minutos (`LOGIN_MAX_FALLOS`, `LOGIN_VENTANA_SEG`, línea 229). Así la clase que sale por una IP compartida de la UTEQ no se bloquea entre sí. El diccionario está acotado a 4096 parejas. La IP sale de `_ip_cliente` (línea 2601): solo se mira `X-Forwarded-For` si quien conecta es de confianza, y se toma el último elemento.

Estado: implementado y probado (`IpClienteTest`, `LimiteDeIntentosTest`, `AuditoriaDeLoginTest`). Desplegado el 4 de diciembre según `INFORME-SEGURIDAD-SUPABASE.md` §4 bis, y de nuevo con el despliegue de las 15:00 UTC: el `api.py` del servidor tiene 2856 líneas y el mismo md5 que el local (`4227c1265ae1ab9abd96e39fffc1003f`), con `_clave_login` y `_peer_confiable` presentes (comprobado por el supervisor). Verificado en producción solo en lo que toca a la IP: la prueba de la cabecera falsificada (apartado 7) muestra que la auditoría registra la IP real. El bloqueo tras cinco fallos no se ejercitó en producción. `LEEME-PRIMERO-AR77.md` §7.4 ya lo describe por pareja. El refuerzo de la cabecera (API-02, apartado 7) está también desplegado.

### 10.4 Otros comportamientos que importan al operar

- Lecturas: `/estado` tiene caché de 3 s, un solo cálculo a la vez, plazo global de 9 s y semáforo de 4 cálculos caros (503 `Servidor ocupado` si se agota). Los datos ilegibles salen ausentes, no como cero.
- Acciones POST: `expulsar` bloquea primero la cuenta y corta la conexión después, en ese orden por requisito. El escritorio no se cierra. `congelar` usa `systemctl freeze` sobre `vncserver-<usuario>.service`.
- `/api/v1/actividad` lee del final del fichero de eventos con paginación por cursor (apartado 12.4).
- Límite de memoria de la unidad: 96 MB; sin medir.

## 11. Supabase Auth, PostgreSQL, RLS, RBAC, JWT y JWKS

Todo el detalle está en `supabase/` y en `ARQUITECTURA-SUPABASE.md`. Aquí solo el mapa.

| Tema | Dónde está |
|---|---|
| Por qué existe y cómo fluye la autenticación | `supabase/docs/arquitectura.md` §1 a §3; `ARQUITECTURA-SUPABASE.md` |
| Modelo de datos (seis tablas, diagrama entidad-relación, funciones) | `supabase/docs/modelo_datos.md` |
| Ajustes del panel de Supabase (registro cerrado, correo, MFA, claves asimétricas) | `supabase/docs/configurar_auth.md` |
| Migraciones | `supabase/migrations/` (nueve ficheros), `supabase/consolidado.sql` |
| Permisos y quién puede tocar qué | `supabase/docs/matriz_permisos.md` |
| Revocar accesos | `supabase/docs/revocacion.md` |
| Respaldo y restauración | `supabase/docs/respaldo.md` |
| Auditoría en la base | `supabase/docs/auditoria.md` |

Puntos clave, con su estado:

- JWT firmado con ES256 y un JWKS público en `<url del proyecto>/auth/v1/.well-known/jwks.json`. `autorizacion_supabase.py` lo descarga, lo guarda en memoria 600 s (`JWKS_TTL_SEG`) y recarga como mucho cada 10 s ante un `kid` desconocido. Estado en el proyecto real: ES256 con un solo `kid`, comprobado el 4 de diciembre (`ARQUITECTURA-SUPABASE.md` §2). Verificación con PyJWT 2.3.0 de jammy: apéndice §13 del mismo documento.
- RLS activada en las seis tablas y privilegios SQL revocados a `anon` y `authenticated`; dos capas a propósito (`matriz_permisos.md` §4).
- RBAC: tablas `roles`, `permisos`, `usuarios_roles`, `roles_permisos`. Un solo rol hoy: `admin`, con 12 permisos (`matriz_permisos.md` §1 y §2). Cadena de seis condiciones en §3.
- Estado de las migraciones, según `supabase/README.md` sección "Estado real": 01 a 08 aplicadas en el proyecto real antes o durante el 4 de diciembre (fecha y método no constan); la 09 (`cerrar_defecto_y_sesion`) aplicada solo a la base local; pendiente de autorización para la nube. Pruebas: `seguridad_rbac.sql` con 24 casos, `TODAS LAS PRUEBAS PASARON` el 4 de diciembre en la base local (supervisor).
- La tabla `public.auditoria` está vacía a propósito; el registro real de eventos es el fichero JSONL de la instancia (`supabase/docs/auditoria.md`).
- La clave de servicio de Supabase no se usa en la instancia ni en la Lambda; solo la clave publicable, que es pública por diseño.

### 11.1 Diagrama de permisos por rol

El detalle rol por permiso está en `supabase/docs/matriz_permisos.md` (apartado 1: ruta a permiso con los 12 permisos; apartado 2: rol por permiso). No se repite aquí. Resumen de cómo encajan los tres ámbitos:

```
 Quién es            Dónde se decide             Qué rol/permiso tiene
 ------------------  --------------------------  ------------------------------------------
 Administrador app   Supabase (mi_sesion)        rol admin -> 12 permisos (matriz_permisos §2)
 Maestro / alumno    Guacamole (MariaDB)         grupo maestros o alumnos -> PERMISOS_SESION (api.py)
 Despliegue          token estático              2 permisos (PERMISOS_SERVICIO)
 Quién enciende EC2  Supabase + IAM de la Lambda infraestructura.encender AND rol IAM
```

La matriz de rutas por identidad está en el apartado 10.2 de este manual. No existe todavía un rol `maestro` ni `soporte` en Supabase: `matriz_permisos.md` §2 explica cómo se añadiría con SQL, sin migración.

### 11.2 Procedimiento para crear usuarios y asignarlos a grupos

Hay dos tipos de cuenta y no se mezclan (`matriz_permisos.md` §6): las de Guacamole son los alumnos y maestros; las de Supabase son las personas que administran.

**Alumno o maestro (Guacamole).** Texto ya escrito en `aulaRemota/ansible/README.md`, sección "Añadir un alumno". Pasos, según el código de hoy:

1. Añadir una entrada a `usuarios_lab` en `inventory/group_vars/lab/main.yml` (nombre, rol, conexión, display, puerto de GNS3, rangos de consola y UDP; el playbook aborta si se solapan).
2. Añadir sus cuatro contraseñas en `secrets.yml`: `pw_linux`, `pw_vnc` (8 caracteres útiles como máximo), `pw_gns3`, `pw_guac`.
3. Ejecutar `ansible-playbook site.yml`.
4. Qué crea cada parte: `usuarios`, `vnc` y `gns3` crean el usuario Linux, el escritorio y GNS3. `03-roles-permisos.sql.j2` crea la cuenta de Guacamole, la mete en su grupo según `guacamole_grupo_por_rol` y crea la conexión "(observar)" con `read-only`.
5. La conexión VNC principal solo la siembra `02-conexiones.sql.j2`, y MariaDB solo la ejecuta con el directorio de datos vacío. En una base ya creada, esa conexión hay que crearla a mano en la interfaz de Guacamole antes de que el permiso del alumno surta efecto. Esto se dedujo leyendo las plantillas; no se probó. El README dice que hay que crear "la conexión y el usuario" en el portal, y el usuario ya lo crea `03-roles-permisos.sql.j2`; esa frase del README está parcialmente desfasada.
6. El nombre de usuario debe cumplir `^[a-z][a-z0-9_-]{0,31}$` o no podrá entrar en la app (`api.py` `_NOMBRE_VALIDO`).

**Administrador de la app (Supabase).** Texto ya escrito en `supabase/docs/primer_administrador.md`: crear la identidad en Supabase Auth (Paso 1), comprobar que el perfil se creó solo (Paso 2), asignar rol y habilitar con `administracion.asignar_rol(...)` y `administracion.habilitar_cuenta(...)` (Paso 3), verificar (Paso 4). Las demás cuentas, "Lo mismo, cuenta por cuenta" (sección "Las demás cuentas"). Revocar: `supabase/docs/revocacion.md`.

## 12. Auditoría: registro de eventos

### 12.1 Dónde y con qué formato

Fichero `/var/log/aula-remota/eventos.jsonl` (ruta `api_eventos_ruta` en `roles/api/defaults/main.yml`), una línea JSON por evento, modo 0640 `root:root`, directorio 0750. Lo escribe `registrar_evento` (`api.py` línea 274) y lo invoca `auditar` (línea 306), que nunca tumba la petición: si no puede escribir, avisa en el journal.

Campos:

| Campo | Siempre | Contenido |
|---|---|---|
| `ts` | sí | UTC, `AAAA-MM-DDThh:mm:ssZ` |
| `quien` | sí | quien actúa, tomado de la identidad autenticada, nunca del cliente; máx. 128 |
| `accion` | sí | una de las siete del vocabulario cerrado `ACCIONES_EVENTO` (línea 142); cualquier otra lanza `ValueError` |
| `objetivo` | sí | sobre qué; máx. 256 |
| `resultado` | sí | `ok` o `rechazado` |
| `uuid`, `correo` | solo con JWT de Supabase | de la identidad autenticada |
| `motivo` | opcional | razón o causa; máx. 512 |

Los campos `resultado`, `uuid` y `correo` son adiciones al esquema mínimo del requerimiento (`propuesta-cuatri/requerimientos-nuevos-10mo.md`, línea 80). El registro no contiene contraseñas ni tokens; hay pruebas que lo comprueban (`AuditoriaTest`, `AuditoriaDeLoginTest`).

### 12.2 Quién escribe cada tipo

| `accion` | Qué la produce | Línea en `api.py` (4 de dic.; la referencia estable es la función) | `objetivo` | `motivo` |
|---|---|---|---|---|
| `acceso` | inicio de sesión (ok, `credenciales` o `bloqueado`) y apertura del propio escritorio | 2662 (bloqueado), 2671 (credenciales), 2684 (correcto) y 2762 (apertura de escritorio) | `api:sesion desde <ip>` o el nombre de la conexión | `credenciales`, `bloqueado` o ausente |
| `observar` | abrir `<conexión> (observar)`; también rechazo de `/escritorio` | 2762 y 2581 (rechazo) | nombre de la conexión | `sin_permiso` si se rechazó |
| `controlar` | un maestro o administrador abre la conexión normal de otra persona | 2762 (`accion_de_conexion`, línea 1670) | nombre de la conexión | ausente |
| `expulsar` | `POST /expulsar`, y su rechazo | 1832 y 2581 (rechazo) | usuario expulsado | el que indique el maestro, o `sin_permiso` |
| `congelar` | `POST /congelar` y `POST /descongelar` | 1900 | usuario | ausente al congelar, `descongelar` al reanudar |
| `salida` | `POST /readmitir` | 1850 | usuario readmitido | `readmitido` |
| `reconocer` | `POST /avisos/reconocer` | 2268 | `aviso:<id>:<clave>` | ausente |

Dos observaciones honestas:

- No hay evento de cierre de sesión. El requerimiento describe `salida` como cierre de sesión; en el código solo se escribe como readmisión. No se encontró ninguna ruta que registre un cierre de sesión.
- `controlar` no tiene endpoint propio: se infiere al abrir el escritorio de otro. Es una decisión de hoy (API-07) que cambia lo que antes salía como `acceso`. Revertirla es cambiar `accion_de_conexion`.

### 12.3 Un ejemplo por tipo de evento

Generadas el 4 de diciembre de 2026 ejecutando `registrar_evento` de `api.py` con los argumentos exactos de cada punto de llamada, escribiendo en un fichero temporal. No son líneas leídas del fichero de la instancia. Los usuarios `alumno1` y `maestro1` son los del inventario; la IP `203.0.113.50`, el correo `admin@ejemplo.invalid`, el UUID y el número de aviso son valores de ejemplo.

```
{"ts":"2026-12-04T13:18:48Z","quien":"alumno1","accion":"acceso","objetivo":"api:sesion desde 203.0.113.50","resultado":"ok"}
{"ts":"2026-12-04T13:18:48Z","quien":"alumno1","accion":"acceso","objetivo":"api:sesion desde 203.0.113.50","resultado":"rechazado","motivo":"credenciales"}
{"ts":"2026-12-04T13:18:48Z","quien":"alumno1","accion":"acceso","objetivo":"api:sesion desde 203.0.113.50","resultado":"rechazado","motivo":"bloqueado"}
{"ts":"2026-12-04T13:18:48Z","quien":"alumno1","accion":"acceso","objetivo":"PC-Alumno-1","resultado":"ok"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"observar","objetivo":"PC-Alumno-1 (observar)","resultado":"ok"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"controlar","objetivo":"PC-Alumno-1","resultado":"ok"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"expulsar","objetivo":"alumno1","resultado":"ok","motivo":"copia en el examen"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"salida","objetivo":"alumno1","resultado":"ok","motivo":"readmitido"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"congelar","objetivo":"alumno1","resultado":"ok"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"congelar","objetivo":"alumno1","resultado":"ok","motivo":"descongelar"}
{"ts":"2026-12-04T13:18:48Z","quien":"maestro1","accion":"reconocer","objetivo":"aviso:12:disco","resultado":"ok"}
{"ts":"2026-12-04T13:18:48Z","quien":"admin@ejemplo.invalid","accion":"expulsar","objetivo":"alumno1","resultado":"rechazado","uuid":"00000000-0000-4000-8000-000000000001","correo":"admin@ejemplo.invalid","motivo":"sin_permiso"}
{"ts":"2026-12-04T13:18:48Z","quien":"admin@ejemplo.invalid","accion":"observar","objetivo":"PC-Alumno-1 (observar)","resultado":"ok","uuid":"00000000-0000-4000-8000-000000000001","correo":"admin@ejemplo.invalid"}
```

Las dos últimas muestran la forma con JWT de Supabase (campos `uuid` y `correo`). Intentar registrar una acción fuera del vocabulario lanza `ValueError: Accion de auditoria no permitida`; se comprobó en la misma ejecución.

Ejemplo del fichero de la instancia: no se leyó. La fila 32 del apartado 3 de `REPORTE-DESPLIEGUE.md` declara que escribía con el esquema del requerimiento el 25 de noviembre. Los registros reales de las pruebas contra el servidor: sin evidencia en este manual.

### 12.4 Rotación (logrotate)

Plantilla: `aulaRemota/ansible/roles/api/templates/logrotate-aula-remota.j2`. Se instala en `/etc/logrotate.d/aula-remota` con la tarea de `roles/api/tasks/main.yml` líneas 132-139, que valida con `logrotate --debug` antes de dejarla. Descripción previa en `REPORTE-DESPLIEGUE.md` líneas 271-273 (diaria, 14 copias, comprimida).

Contenido de hoy: `daily`, `maxsize 20M` (añadido hoy, API-05; la tarea de rotación cambió en el despliegue del 4 de diciembre, pero no se comprobó en el servidor que `maxsize` actúe), `rotate 14` (`api_eventos_rotaciones`), `compress`, `delaycompress`, `missingok`, `notifempty`, `create 0640 root root`. No usa `copytruncate`: la API abre el fichero solo durante cada escritura, así que no necesita reabrirlo.

Reserva a revisar: el comentario de la plantilla dice que `maxsize` limita el fichero dentro del día. logrotate solo evalúa esa condición cuando se ejecuta; si en la instancia corre una vez al día, el límite de 20 MB no actúa antes. No se comprobó cómo se invoca logrotate en la instancia.

Capacidad: el disco es de 30 GB y comparte volumen con imágenes de Docker y proyectos de GNS3, de ahí la rotación.

### 12.5 Consultar y filtrar eventos

- En el servidor: el `tail -f` y el filtro con `jq` ya escritos están en `aulaRemota/REPORTE-DESPLIEGUE.md`, sección "Consultar el registro de eventos" (líneas 672-673). Este manual no los repite. `jq` no está instalado en la máquina donde se escribió, así que no se ejecutaron aquí.
- Los ficheros rotados `eventos.jsonl.1`, `.2.gz`, etc. solo se leen por SSH o Session Manager.
- Por la API: `GET /api/v1/actividad?tipo=<todo|sesiones|sistema|seguridad>&limite=<1..100>&desde=<cursor>` (`actividad`, `api.py` línea 423). Devuelve `eventos`, `hay_mas`, `siguiente_desde` y `total`. Cursor `"<ts>|<desplazamiento en bytes>"`. Solo lee el fichero vivo, no los rotados. Clasificación en `_tipo_evento`: `seguridad` para `expulsar` y para `salida` con motivo `readmitido`; `sesiones` para `acceso`, `salida`, `observar`, `controlar` y `congelar`; el resto, `sistema`.
- Pruebas: `ActividadPaginadaTest` en `test_api_coste_y_campos.py`.

## 13. Apache Guacamole: bloqueo por intentos (`guacamole-auth-ban`)

- Activación: `BAN_ENABLED: "true"` en el compose; la tarea "Comprobar que auth-ban esta activo en el GUACAMOLE_HOME generado" (`roles/docker_stack/tasks/main.yml` línea 215) exige la variable y el jar. Estado: implementado y con comprobación en el despliegue; `CONTINUAR-CODEX.md` línea 145 lo da por activo, con guacd 1.6.0.
- Política de bloqueo (intentos y duración): el repositorio no fija ningún valor `ban-*`. Rige lo que traiga la extensión por defecto. Los valores por defecto de la extensión no se comprobaron en la instancia ni en su documentación desde este trabajo. Si se necesita citar cifras, hay que leerlas en la instancia o en la documentación oficial de Guacamole 1.6.0.
- Que el bloqueo vea la IP real depende de `REMOTE_IP_VALVE_ENABLED` y de que Cloudflare esté en DNS-only (apartados 6 y 9).
- Evidencia de un bloqueo ocurrido: ninguna.

## 14. La app Flutter

Código: `app_movil/lib/` (`main.dart`, `nucleo.dart` cliente HTTP y sesión, `modelos.dart`, `pantallas.dart` con las ocho pantallas, `acceso_supabase.dart` acceso con Supabase, `bloqueo.dart` PIN y biometría, `escritorio.dart` vista web de Guacamole, `vista_previa.dart`). Qué va en cada pantalla y por qué: `ARQUITECTURA-APP.md`. Informe de avance: `REPORTE-AVANCE-APP-AR77-2026-12-03.md`.

- Habla con la API por HTTPS (`/api/`) y con la Lambda por su Function URL. No guarda claves de AWS.
- Dependencias de `pubspec.yaml`: `http`, `supabase_flutter`, `webview_flutter`, `flutter_secure_storage`, `local_auth`, `shared_preferences`, `crypto`.
- Android: `allowBackup="false"` y reglas de extracción en el manifiesto (APP-05); el APK sigue firmado con la clave de depuración hasta que se cree un almacén de claves (APP-02, parcial). Procedimiento de firma: informe de la ronda 1, bloque D.
- Pruebas: `flutter analyze` limpio y `flutter test` con 529 pruebas verdes al cierre, ejecutados por el supervisor. Este manual no los repitió.
- Icono: adaptable de Android (`res/mipmap-anydpi-v26/ic_launcher.xml` más los dos vectores de `res/drawable/`) y cinco PNG de respaldo de 48 a 192 px para API 25 y anteriores. Se generaron el 4 de diciembre desde `marca/icono-android-primer-plano.svg` e `icono-android-fondo.svg`; los `pathData` de los vectores son idénticos a los `d` de los SVG. Sin comprobar: cómo lo recorta la máscara de cada fabricante, que solo se ve en un teléfono.
- Se compila con `app_movil/compilar-produccion.ps1`. `LEEME-PRIMERO-AR77.md` §8.8 describe un `compilar-pruebas.ps1` que genera un APK con el token estático incrustado y entra sin login; ese script no existe hoy en el árbol del proyecto (búsqueda en toda la carpeta) y el token estático ya no es administrador (apartado 10.1). Cualquier APK de pruebas anterior no se reparte.
- Las capturas del 3 de diciembre en `app_movil/capturas_telefono/2026-12-03-texto130/` salen de la vista previa con datos de demostración, no del sistema real (hallazgo NUEVO-03). Sirven como evidencia de interfaz, no de medición del servidor.
- Sin evidencia: no hay captura de un inicio de sesión correcto contra producción. En `app_movil/capturas_telefono/2026-12-03-produccion/` la captura `04_respuesta.png` es el rechazo de credenciales (hallazgo NUEVO-04).
- Pendiente declarado: la serie de revisiones cada 30 minutos de las últimas 12 horas (PLI-02) no existe; la API no la publica y la app no la inventa.

## 15. Apagado automático y encendido bajo demanda

### 15.1 Dónde está definido

Rol `aulaRemota/ansible/roles/apagado/`:

- Valores: `defaults/main.yml` (22:30, zona `America/Mexico_City`, 40 minutos de inactividad, 15 de gracia, aviso de 2 minutos, comprobación cada 5 minutos).
- Lógica: `files/comprobar-apagado.py`.
- Timer y servicio systemd: `templates/aula-remota-apagado.timer.j2` y `aula-remota-apagado.service.j2`.
- Configuración que lee la API para mostrar la cuenta atrás: `/etc/aula-remota/apagado.json`, escrita por el mismo rol.
- Ninguna variable del inventario lo sobrescribe (`ENTREGA.md` apartado 5).

### 15.2 Configuración del timer de systemd

`OnBootSec=5min`, `OnUnitActiveSec=5min`, `AccuracySec=30s`, activa `aula-remota-apagado.service` (tipo `oneshot`). El timer se habilita según `apagado_activo`. La unidad toma las credenciales de Guacamole de `/etc/aula-remota-api.env` en lugar de duplicarlas.

### 15.3 Lógica de detección de inactividad

Orden de decisión de `main` en `comprobar-apagado.py`:

1. Si existe la bandera `/etc/aula-remota/no-apagar`, no hace nada.
2. Si `AR_APAGADO_ACTIVO` no está activo, no hace nada.
3. Si lleva menos de 15 minutos encendida (gracia), anota actividad y no decide.
4. Hora fija: si la hora local de `America/Mexico_City` es 22:30 o posterior, programa `shutdown -h +2`. La zona es explícita porque la instancia corre en UTC. Ojo: la condición es "hora actual mayor o igual a las 22:30 del mismo día", así que una instancia encendida a las 23:00 se apagaría tras la gracia, salvo que esté la bandera.
5. Inactividad: consulta `activeConnections` de la API REST de Guacamole, no el historial de la base (que deja sesiones fantasma). Si hay conexiones, reinicia el contador. Si no hay ninguna durante 40 minutos o más desde la última marca (`/var/lib/aula-remota/ultima-actividad`), apaga.
6. Fallo seguro: si Guacamole no responde, la actividad es "desconocida", no se apaga por inactividad y no se toca la marca. El apagado por hora sí se aplica.

Pruebas: `tests/test_api_apagado.py` (lado API). El despliegue ejecuta el script en modo simulación (`AR_APAGADO_SIMULAR=1`) y falla si no puede consultar Guacamole (tarea "Probar el script en modo simulacion" en `roles/apagado/tasks/main.yml`). Resultado en la instancia: timer activo y simulación probada el 25 de noviembre (`REPORTE-DESPLIEGUE.md` filas 36-38). Un apagado real por hora o por inactividad: sin evidencia.

### 15.4 Estado: desarmado

Hoy el apagado está instalado pero desarmado por la bandera `no-apagar`, según `LEEME-PRIMERO-AR77.md` §8.11 ("la bandera estaba puesta el 3 de diciembre"), `ENTREGA.md` apartado 5 y `aulaRemota/proteger-demo.sh`. Con la bandera presente no se apaga por ningún motivo.

**NUEVO-12, comprobado en el servidor el 4 de diciembre.** Hay que separar dos cosas que la documentación mezclaba. El **temporizador** `aula-remota-apagado.timer` está `enabled` y `active` desde el 25 de noviembre (las unidades son de esa fecha; el despliegue de hoy no lo tocó, porque el rol `apagado` no se ejecutó con las etiquetas `api,caddy`) y **comprueba cada 5 minutos**, dejando en el journal `Desactivado: existe /etc/aula-remota/no-apagar`. El **apagado**, en cambio, está **desarmado**: lo frena esa bandera, creada el 3 de diciembre a las 20:54. `AUTORIZACIONES-PENDIENTES.md` §2.2 decía que había que "rearmar" un temporizador desactivado, y se corrigió el mismo día. Armar el apagado es `sudo rm /etc/aula-remota/no-apagar`; desarmarlo, `sudo touch`. **Y los 5 minutos no son el plazo del apagado:** según `/etc/aula-remota/apagado.json` apagaría a las 22:30 (America/Mexico_City) o tras 40 minutos de inactividad, con 15 de gracia, y los 5 minutos son cada cuánto se evalúa esa regla. En la práctica, si el laboratorio lleva ya más de 55 minutos ocioso o han pasado las 22:30, borrar la bandera puede apagarlo en la siguiente comprobación; si está en uso, no se apaga.

### 15.5 Cómo se arma y cómo se desarma

- Desarmar (parar el apagado): crear la bandera en la instancia. Es lo que hace `aulaRemota/proteger-demo.sh` con `sudo touch /etc/aula-remota/no-apagar`.
- Armar (que apague): borrar la bandera con `sudo rm /etc/aula-remota/no-apagar` y comprobar que `systemctl is-active aula-remota-apagado.timer` dice `active`. Lo documentan `ENTREGA.md` apartado 5 y `REPORTE-DESPLIEGUE.md` sección "Armar o desarmar el apagado automático".
- Versión permanente: `apagado_activo` en `roles/apagado/defaults/main.yml` (por defecto `true`) y `ansible-playbook site.yml --tags apagado`. Con `false` el timer ni se arranca. Ansible nunca crea ni borra la bandera (se comprobó con una búsqueda en `roles/` y `playbooks/`: solo aparece como variable y en el script), de modo que un despliegue con `--tags apagado` no desarma ni arma por sí solo. `ENTREGA.md` apartado 5 la llama "version persistente"; la persistencia se refiere al timer, no a la bandera.
- Qué se ve: la API refleja la bandera con `activo: false` y `motivo_inactivo: bandera` (`LEEME-PRIMERO-AR77.md` §8.11).

**Advertencia.** Armar el apagado durante una presentación apaga el laboratorio: a las 22:30 de México, o 40 minutos después de la última sesión pasados los 15 minutos de gracia. La instancia solo vuelve a encenderse desde la app o desde la Lambda, y al volver la IP pública cambia. Armarlo después de la presentación, no durante: el timer ya corre cada 5 minutos, así que borrar la bandera arma el apagado de inmediato (NUEVO-12, apartado 15.4). El olvido contrario también cuesta: con la bandera puesta la instancia se queda encendida y gasta crédito.

### 15.6 Encendido: Lambda

`aulaRemota/lambda/encender.py` acepta `POST` con `estado`, `encender`, `apagar` y `reiniciar`; los dos últimos exigen `"confirmado": true`. Cada acción exige su permiso de Supabase (`infraestructura.consultar`, `.encender`, `.apagar`, `.reiniciar`) además de `app.acceder`, y el rol IAM acota las operaciones a esta instancia (apartado 3.3). Si Supabase no responde, 503 y no se ejecuta nada. Un encendido real desde la app: sin evidencia (`LEEME-PRIMERO-AR77.md` §6.5: la instancia llevaba días encendida).

Vía de emergencia, fuera de la app: `aws ec2 start-instances` con credenciales de administrador. En `ARQUITECTURA-SUPABASE.md` §13 consta una prueba con `DryRun` que AWS contestó como autorizada para start, stop y reboot.

## 16. Monitoreo real

Lo que existe:

- La API: `/api/v1/estado` (recursos, servicios, sesiones, apagado, avisos), `/recursos`, `/servicios`, `/sesiones`, `/alertas`, `/avisos`. Umbrales en `UMBRAL` de `api.py`: CPU y RAM 80 % y 92 %, disco 80 % y 92 %.
- Historial de avisos en SQLite, `/var/lib/aula-remota/avisos.db`, con ciclo de vida (abierta, reconocida, resuelta) y poda a 90 días o 2000 resueltos. Pruebas: `test_api_avisos.py`, `test_api_alertas.py`.
- `journalctl -u <unidad>` para cada servicio (`aula-remota-api`, `aula-remota-apagado.service`, `aula-remota-dns.service`).
- Logs de la Lambda en el grupo de CloudWatch propio.
- AWS Budgets: avisos por correo, no un tope.
- La app muestra todo lo anterior en las pantallas Inicio, Sistema, Sesiones, Actividad y Avisos.

Lo que no existe: Grafana no está en el proyecto (ni rol, ni servicio en el compose, ni configuración), aunque aparece en el acta y por tanto en el póster (`LEEME-PRIMERO-AR77.md` §6.5). CloudWatch no tiene paneles ni alarmas; la alarma de `Throttles` es solo una propuesta comentada. No hay alerta externa si la propia instancia está caída: de eso solo informa la Lambda con `estado`.

Medición de consumo antes y después de las optimizaciones: sin evidencia (apartado 8.3).

## 17. Seguridad

### 17.1 Medidas implementadas y su evidencia

La columna "Verificación" dice quién comprobó y cuándo; no es una verificación nueva de este manual.

| Medida | Implementada en | Verificación |
|---|---|---|
| EBS cifrado | `ec2.tf` línea 52 | `Encrypted: true` el 25 de nov (reporte, fila 2); estado local de Terraform |
| IMDSv2 obligatorio | `ec2.tf` línea 65 | solo lectura de código |
| Puerto 22 limitado a tres redes | `security_groups.tf`, `terraform.tfvars` | `LEEME-PRIMERO-AR77.md` §6.2 (3 de dic) |
| Puerto 81 cerrado | retirado del código (NUB-08) | no aplicado en AWS |
| 8000 y 8080 cerrados | `terraform.tfvars` | el estado local de Terraform ya no contiene esas reglas; el reporte del 25 de nov dejaba el 8000 abierto a propósito. No se verificó hoy desde internet |
| Session Manager | `ssm.tf`, rol `base` | agente en línea 3.3.4793.0, `ARQUITECTURA-SUPABASE.md` §13 |
| sshd endurecido | rol `base` | reporte fila 42 (25 de nov) |
| hidepid | rol `base` | reporte filas 40-41 |
| Bloqueo por intentos en Guacamole | `BAN_ENABLED` en el compose | tarea del despliegue; sin evidencia de un bloqueo real |
| Límite de intentos en la API por (IP, usuario) | `api.py` | pruebas pasan hoy (local); **desplegado** el 4 de diciembre (`INFORME-SEGURIDAD-SUPABASE.md` §4 bis y el despliegue de las 15:00 UTC: `_clave_login` presente en el servidor, md5 de `api.py` idéntico al local). En producción solo se verificó la IP que se cuenta (fila siguiente); el bloqueo tras cinco fallos no se ejercitó |
| Refuerzo de la cabecera `X-Forwarded-For` (API-02: línea `header_up` y último elemento con `_peer_confiable`) | `Caddyfile.j2` línea 29, `api.py` | local: `IpClienteTest`. **Desplegado** el 4 de diciembre (línea 23 del Caddyfile del servidor; `_peer_confiable` presente) y **verificado en producción**: con `X-Forwarded-For: 203.0.113.99` falsificada, la auditoría registró la IP real `(IP publica del cliente, omitida)`. Es refuerzo: no había vulnerabilidad (`cierre/EVIDENCIA-CADDY-XFF.md`) |
| Token estático reducido a dos permisos | `PERMISOS_SERVICIO` | ya no es administrador en la API desplegada (`/actividad` = 403, `INFORME-SEGURIDAD-SUPABASE.md` §4 bis). El cambio de hoy (API-06), que sustituye `escritorios.observar` por `despliegue.comprobar`, está **desplegado y verificado en producción**: línea de auditoría `observar` / `rechazado` / `sin_permiso` de `servicio-despliegue` a las 15:00:53 UTC del 4 de diciembre |
| Revalidación de sesiones de Guacamole, incluido `GET /api/v1/escritorio` (`RUTAS_SENSIBLES`) | `api.py` | probado solo en local; **desplegado** el 4 de diciembre (símbolo presente en el servidor). No se ejercitó contra producción |
| Techo de coste de `GET /api/v1/estado` (`ESTADO_PLAZO_SEG`) | `api.py` | probado solo en local; **desplegado** el 4 de diciembre (símbolo presente en el servidor) |
| JWT ES256 con algoritmo fijado | `autorizacion_supabase.py` | pruebas pasan hoy; desplegado el 4 de diciembre (md5 `1bf99193cc196948aabb094c83ac2126`, idéntico al local); apéndice §13 de `ARQUITECTURA-SUPABASE.md` |
| Registro de eventos sin secretos | `api.py` | pruebas pasan hoy; reporte fila 33 |
| Presupuesto con avisos | `budgets.tf` | estado local de Terraform |
| Privilegios de `anon` revocados en Supabase | migración 08 | aplicada en el proyecto real el 4 de dic, según `INFORME-SEGURIDAD-SUPABASE.md`; `integracion_anon.py` contra base local |
| Defecto de `EXECUTE` cerrado | migración 09 | solo base local; **sigue sin aplicarse** al proyecto real de Supabase (SUP-05 y SUP-07). Requiere autorización de Angel |
| Puerto 81 cerrado en AWS | `terraform apply` (NUB-08) | **sigue sin aplicarse**. Requiere autorización de Angel |
| Copia de seguridad de Android desactivada | `AndroidManifest.xml` | manifiesto fusionado de release, supervisor |
| Secretos fuera de git | `.gitignore` de la raíz y de `aulaRemota/` | 15 de 15 rutas ignoradas en un repositorio temporal; el de la raíz no se probó con git real |

### 17.2 Session Manager

Configuración: `aulaRemota/ssm.tf` (política `AmazonSSMManagedInstanceCore` sobre el rol de la instancia y perfil asociado a `aws_instance.demo_ar_ec2`); el comando de acceso sale del output `session_manager_comando` en `outputs.tf`; el rol `base` mantiene el agente activo. Comprobación de registro: `aws ssm describe-instance-information --profile aula-remota` (texto del propio output; no se ejecutó). Cada sesión queda en CloudTrail con quien la abrió. El puerto 22 no está cerrado todavía: es una decisión pendiente (`LEEME-PRIMERO-AR77.md` §7.3).

### 17.3 Política de bloqueo `guacamole-auth-ban`

Ver el apartado 13.

### 17.4 Cifrado EBS

Ver el apartado 3.1. Capturas de consola de AWS del cifrado, del presupuesto o de Session Manager: sin evidencia gráfica. Las 242 imágenes PNG del proyecto (alcance: sin `build`, `node_modules`, `.dart_tool`, `.git`, `.next`, `out` ni `.claude`) son capturas de la app, fallos de prueba, golden, póster y marca; **ninguna es de AWS**.

### 17.5 Diagrama de redes de Docker

Apartado 6.

### 17.6 Procedimiento de verificación de seguridad

Se ejecuta con autorización de Angel, en este orden. Lo que va contra el servidor lo ejecuta una persona; nada de esto se ejecutó para escribir este manual salvo lo marcado.

1. Local, sin riesgo: pruebas de la API y de la Lambda (`(cd aulaRemota/ansible && python -m pytest tests -q)`; `(cd aulaRemota/lambda && python -m pytest -q)`) y los cuatro validadores, en un bucle: `(cd aulaRemota/ansible && for f in tests/validar_*.py; do python -I "$f" || exit 1; done)`, que debe sacar cuatro líneas OK. No uses `python -I tests/validar_*.py`: el shell pasa los cuatro ficheros como argumentos a un solo `python`, que ejecuta solo el primero, ignora los otros tres en silencio y sale con código 0, lo que da la falsa impresión de que pasaron los cuatro. Ejecutadas hoy: pasan, los cuatro por separado.
2. Local: pruebas SQL de Supabase contra la base local con Docker (`supabase/tests/seguridad_rbac.sql`, 24 casos) y `python -I supabase/tests/validar_sql.py`. Resultados del supervisor.
3. Local: `terraform validate` y `terraform fmt -check -recursive`. Resultados del supervisor.
4. Contra el servidor, solo lectura, con `aulaRemota/probar-api.ps1 -Servidor https://lab.aulasremotas.net -Usuario <cuenta>`. Por defecto solo lee; las acciones que cortan sesiones exigen `-IncluirAcciones` y confirmación escrita. Última ejecución registrada: 13 aprobadas y 0 fallidas con cuenta de maestro y otras 13 con alumno (`LEEME-PRIMERO-AR77.md` §6.3, 3 de diciembre). La versión de hoy del script añade expulsar y readmitir y no se ejecutó (PLI-01 queda abierto).
5. Contra el servidor, que el token de despliegue ya no abre escritorios: `roles/api/tasks/main.yml` tiene una tarea nueva que exige 403 en `/api/v1/escritorio` con ese token. Se ejecutó en el despliegue del 4 de diciembre y la API rechazó: la auditoría del servidor tiene la línea `observar` / `rechazado` / `sin_permiso` de las 15:00:53 UTC (apartado 8). Ojo con NUEVO-13: esta comprobación escribe esa línea en `eventos.jsonl` en **cada** despliegue, así que no es de una persona (apartado 21.2).
6. Contra el servidor, que el puerto 8000 y el 8080 no responden desde internet, y que 5902-5905, 3306 y 4822 no están expuestos (`DESPLIEGUE.md`, "Puertos abiertos"). Sin ejecución reciente.
7. Supabase real: que `anon` sigue sin entrar, con `POST <url>/rest/v1/rpc/tiene_permiso` con la clave publicable y sin token de usuario, debe dar 401 o 403 (`supabase/README.md`, "Aplicar un cambio nuevo al proyecto real").
8. Lo que falta en la lista de evidencias: un inicio de sesión correcto contra producción con captura (hallazgo NUEVO-04).

## 18. Pipeline de integración

- Archivo de configuración: `aulaRemota/.github/workflows/validar.yml`. Ojo con la ruta: está dentro de `aulaRemota/`, no en una carpeta `.github` de la raíz del proyecto, que no es un repositorio.
- Etapas, descritas en la cabecera del propio fichero y en `LEEME-PRIMERO-AR77.md` §7.1: cuatro trabajos.
  - `Terraform`: `terraform fmt -check -recursive -diff`, `init -backend=false`, `validate` (versión 1.9.8).
  - `Ansible`: copia `secrets.example.yml` a `secrets.yml`, `ansible-playbook site.yml --syntax-check`, compila todas las plantillas Jinja, `ansible-lint site.yml roles/`.
  - `Python de la instancia`: `pyflakes` y `py_compile` sobre `api.py`, `comprobar-apagado.py`, `actualizar_dns_cloudflare.py` y `encender.py`; ejecuta `test_dns_dinamico.py` y `validar_dns_dinamico.py`.
  - `Resultado`: falla si alguno falló e informa que el despliegue sigue siendo manual.
- No despliega ni lleva secretos: lo exige el requerimiento.
- Qué no cubre: no ejecuta las 253 pruebas de la API, ni las 72 de la Lambda, ni las de Flutter, ni las SQL de Supabase. Las pruebas de la API solo corren en esta máquina.
- Estado: en el repositorio `aulaRemota`, `git ls-files .github` no devuelve ficheros: el workflow no está versionado, así que no ha corrido nunca. Resultados de una ejecución en GitHub: sin evidencia. Guía para interpretar resultados y procedimiento de corrección: el mensaje final del trabajo `Resultado` dice que no se despliegue hasta corregir; no hay una guía escrita aparte. Eso queda sin evidencia.
- Para encenderlo hace falta un commit y un push que autorice Angel (`LEEME-PRIMERO-AR77.md` §7.1, con el aviso del fichero PEM de la raíz).

## 19. Costos por escenario

Todas las cifras son estimaciones escritas en el repositorio, no facturas. El gasto facturado del mes: sin evidencia (la única cifra registrada es "gasto 0.0 USD" contra el presupuesto el 4 de diciembre, en `ARQUITECTURA-SUPABASE.md`).

Fuentes: `aulaRemota/README.md` sección "Coste aproximado", `aulaRemota/REPORTE-DESPLIEGUE.md` sección 8 "Costos" y `aulaRemota/DESPLIEGUE.md` sección "Costo". Escenarios que esas fuentes describen:

| Escenario | Estimación escrita | Dónde |
|---|---|---|
| `t3.small` encendida todo el mes, con IPv4 y disco | unos 21 USD al mes (15 de cómputo, 3.6 de IPv4, 2.4 de disco) | `DESPLIEGUE.md` "Costo", `variables.tf` |
| `t3.small` solo 40 horas al mes | unos 3.4 USD, cálculo proporcional | `DESPLIEGUE.md` "Costo" |
| `m7i-flex.large` encendida todo el mes | unos 72 USD al mes (0.098 USD por hora) | `REPORTE-DESPLIEGUE.md` §8 |
| Instancia apagada | solo disco, cerca de 2.4 USD al mes | `README.md` "Coste aproximado" |
| Presupuesto de la cuenta | 25 USD al mes, aviso sin tope | `budgets.tf` |

Discrepancias entre esos documentos, sin resolver:

- `README.md` pone la hora de `m7i-flex.large` en unos 0.10 USD y dice que la IPv4 se cobra solo mientras corre; `REPORTE-DESPLIEGUE.md` §8 dice que la IPv4 se cobra "también con la instancia apagada" y que la Elastic IP se conserva. No existe Elastic IP en el código ni en el estado, así que esa frase del reporte está desfasada.
- Ninguna de las cifras de precio se verificó contra AWS (`DESPLIEGUE.md` lo reconoce).
- Evidencia de un apagado y un encendido automáticos reales con su efecto en la factura: sin evidencia.

## 20. Respaldos y restauración

### 20.1 Lo que hay y lo que no hay

Dicho sin rodeos, a 4 de diciembre de 2026:

- No existe ningún snapshot del volumen del laboratorio. Lo dicen `aulaRemota/snapshots.tf` (cabecera: "Hasta entonces no existe ni un snapshot"), `ENTREGA.md` apartado 4 y `AUTORIZACIONES-PENDIENTES.md`.
- Existe una política propuesta en el código y sin aplicar: `aulaRemota/snapshots.tf` (Data Lifecycle Manager, un snapshot diario a las 09:00 UTC, retención de 7, filtrada por la etiqueta del volumen). Aplicarla es un `terraform apply` que autoriza Angel; el plan esperado es tres a crear y ninguno a cambiar ni destruir.
- No se ha comprobado: que la clave KMS del volumen acepte al rol de DLM, el coste real, ni que DLM conserve los snapshots de un volumen borrado.
- No hay copia de la base de datos de Guacamole: una búsqueda de `mysqldump` y `mariadb-dump` en `aulaRemota/` no encuentra nada. La base vive en `db_data` dentro del volumen raíz.
- El registro de eventos y el historial de avisos viven en el mismo volumen. Perder el volumen pierde ambos (`supabase/docs/auditoria.md`).
- El volumen se borra con la instancia (`delete_on_termination = true`).
- `files/npm-state.tar.gz` (respaldo cifrado con ansible-vault del estado de Nginx Proxy Manager, usado por `playbooks/backup-npm.yml`) no está en el disco: se borró del árbol (`git status` lo marca ` D`) y solo vive en el commit `b11ab1c` (120364 bytes). Caddy sustituyó a NPM, así que ese respaldo ya no corresponde a un servicio activo. No es un respaldo del laboratorio.
- Supabase: el procedimiento está escrito en `supabase/docs/respaldo.md`, con una tabla de registro con columnas separadas para "respaldo creado" y "restauración comprobada". Ningún comando del procedimiento se ejecutó: hoy no existe ni un respaldo ni una restauración comprobada de Supabase.
- El estado de Terraform solo existe en el disco local, con copias `terraform.tfstate.backup` y un respaldo manual del 25 de noviembre; no cuentan como respaldo fuera de esta máquina.

- Copias previas al despliegue del 4 de diciembre (solo de la API y de Caddy, no del laboratorio ni de sus datos): en el servidor, `/opt/aula-remota-api/api.py.2026-12-04-antes-del-cierre` (las 2158 líneas anteriores), `/opt/aula-remota-api/autorizacion_supabase.py.2026-12-04-antes-del-cierre`, `/home/ubuntu/portal-guacamole/Caddyfile.2026-12-04-antes-del-cierre` y `/etc/aula-remota-api.env.2026-12-04-antes-del-cierre`, más el tarball `/home/ubuntu/respaldo-api-caddy-2026-12-04-antes-del-cierre.tar.gz`. Ese tarball se bajó además al proyecto: `cierre/respaldo-api-anterior-al-despliegue-2026-12-04.tar.gz`, porque un `terraform apply` puede recrear la instancia y llevarse las copias del servidor (pasó el 29 de noviembre). Ansible guarda además sus propias copias fechadas del Caddyfile (hay seis). Cómo volver atrás: apartado 21.2.

Respaldo del laboratorio y de sus datos (volumen, MariaDB, eventos, avisos, Supabase): ninguno. Restauración comprobada: ninguna, tampoco de las copias de la API y de Caddy.

### 20.2 Procedimiento de restauración (escrito, nunca ejecutado)

`ENTREGA.md` apartado 4: caso A (la instancia existe y el disco está dañado) y caso B (la instancia se perdió). Sin snapshot no tiene punto de partida; mientras tanto sirve un snapshot manual desde la consola de EC2, que debe hacer Angel. Cuando se ejecute por primera vez conviene hacerlo en una instancia de prueba. Reconstrucción sin datos: `terraform apply` y `ansible-playbook site.yml` dejan un laboratorio funcional pero vacío.

Supabase: restauración en `supabase/docs/respaldo.md`, solo en local o en un proyecto nuevo, nunca sobre el real. Dos riesgos marcados como no ensayados: el trigger de perfiles al cargar `auth.users` y los duplicados de rol y permisos del consolidado.

## 21. Despliegue, actualización y mantenimiento

### 21.1 Despliegue desde cero

Guía completa: `aulaRemota/DESPLIEGUE.md` (secretos, requisitos, infraestructura, DNS dinámico, configuración del servidor, lo que queda manual). Es un documento que otro agente está reescribiendo en este momento: no se cita por número de línea. Resumen de la secuencia: credenciales de AWS, `terraform apply` con las puertas del apartado 4, secretos de Ansible, `ansible-playbook site.yml` y lectura del `PLAY RECAP`. El tiempo total no está cronometrado; el póster lo marca como meta, no como resultado (`LEEME-PRIMERO-AR77.md` §7.7).

### 21.2 Actualizar la API, el proxy o un rol

- Un solo componente: `ansible-playbook site.yml --tags api` (o `docker`, `caddy`, `apagado`). Etiquetas en la cabecera de `site.yml`.
- Cambiar de proxy o volver a NPM: `aulaRemota/ansible/README.md`, sección "Cambio de NPM a Caddy".
- Despliegue de la ronda de hoy: la API nueva y la tarea de comprobación del token de servicio (API-06) cambian el contrato del despliegue. Aplicarlos juntos. Un servidor con la API nueva y un playbook viejo, o al revés, falla en la tarea de escritorio. Los tokens de sesión emitidos antes se pierden al reiniciar el servicio. La corrección de X-Forwarded-For (API-02) es un refuerzo con cualquiera de sus dos mitades por separado (`AUTORIZACIONES-PENDIENTES.md`); no había agujero que cerrar.
- **Despliegue que funcionó, 4 de diciembre de 2026, 15:00 UTC (09:00 en America/Mexico_City).** Desde WSL, con el arreglo de `LEEME-PRIMERO-AR77.md` §8.1 y el multiplexado SSH que recomienda `ansible.cfg`:

  ```
  export ANSIBLE_CONFIG="$PWD/ansible.cfg"
  ansible-playbook site.yml --tags api,caddy
  ```

  Resultado: `ok=39  changed=7  unreachable=0  failed=0`, código de salida 0 (salida completa en `cierre/salida-despliegue-2026-12-04.txt`). Las siete tareas que cambiaron: escribir el Caddyfile, aplicar la recarga de Caddy, la rotación del registro de eventos, instalar `api.py`, instalar `autorizacion_supabase.py`, escribir el fichero de entorno y aplicar los cambios pendientes (que reinicia la API).
- Qué comprobó el supervisor contra el servidor después (no lo dice el playbook): `api.py` con 2856 líneas (antes 2158) y md5 `4227c1265ae1ab9abd96e39fffc1003f`, idéntico al local; `autorizacion_supabase.py` con md5 `1bf99193cc196948aabb094c83ac2126`, idéntico; presentes `_peer_confiable`, `RUTAS_SENSIBLES`, `ESTADO_PLAZO_SEG`, `_clave_login` y `PERMISOS_SERVICIO`; `AR_PROXY_CONFIABLE=172.16.0.0/12`; `aula-remota-api` activo desde las 15:00:46 UTC sin errores en el journal; la ruta de salud responde 200 — desde fuera es `https://lab.aulasremotas.net/api/v1/salud`, y `/salud` a secas da 404 — y `GET /api/v1/estado` sin token responde 401 desde fuera por HTTPS. Verificado además en producción: la cabecera falsificada (apartado 7) y API-06 (apartado 8).
- Alcance: **solo se desplegaron las dos primeras filas del Grupo 4** (API y Caddy). Siguen sin hacerse, y necesitan autorización de Angel: la migración 09 en el proyecto real de Supabase (SUP-05 y SUP-07) y el `terraform apply` que cierra el puerto 81 (NUB-08). El Grupo 4 no está completo.
- Las suites se reejecutaron antes de desplegar (solo prueban en local): Flutter 529, API 253 (105 subpruebas), Lambda 72, los cuatro validadores OK, el validador de SQL correcto, `terraform validate` y `fmt` limpios. Los dieciséis golden conservan sus horas; ninguno se regeneró.
- Otros datos del despliegue: la base SQLite de avisos existía y tenía 0 filas, así que la poda de avisos resueltos que trae el código nuevo no borró nada. No había nadie en el laboratorio (cero sesiones VNC y cero usuarios conectados).
- **NUEVO-13.** La tarea de `roles/api/tasks/main.yml` que pide `GET /api/v1/escritorio` con el token de despliegue y espera un 403 deja una línea `rechazado` en `eventos.jsonl` en **cada** despliegue (la de las 15:00:53 UTC citada en el apartado 8). Eso **no** es un defecto: la auditoría registra intentos y ese intento ocurrió de verdad. Lo que hay que saber es que esa línea de `servicio-despliegue` la escribe el playbook, no una persona, y el comentario del rol no lo decía; se corrigió el 4 de diciembre. Queda un comentario que sí describe mal el código, en `api.py` línea 937: dice que se auditan los rechazos «de una identidad de Supabase», y la puerta de la línea 2565 incluye también `"servicio"`. Ese **no** se tocó, a propósito, para no romper la igualdad de md5 entre el servidor y el código (apartado 21.2).
- **Volver atrás.** Copiar los dos `.py` de las copias `.2026-12-04-antes-del-cierre` de vuelta a `/opt/aula-remota-api/` (sin el sufijo) y ejecutar `systemctl restart aula-remota-api`. **No** se vuelve atrás relanzando el rol: sus comprobaciones nuevas esperan respuestas que la API vieja no da. Las copias y dónde están: apartado 20.1. La vuelta atrás no se ha ensayado.
- Supabase: la migración 09 se aplica solo por el procedimiento de `supabase/README.md`, con respaldo previo y sin ejecutar `consolidado.sql` sobre el proyecto en uso. **Sigue pendiente.**
- La Lambda: `terraform apply` con las puertas del apartado 4; el código se empaqueta desde `lambda/`.
- Cambiar el tipo de instancia: `REPORTE-DESPLIEGUE.md` apartado 7 (el plan debe decir un cambio, cero a crear, cero a destruir). Hacerlo el día anterior a una presentación.

### 21.3 Mantenimiento

- Si el SSH deja de responder, la IP del administrador cambió: `scripts/actualizar-ip-admin.ps1 -Listar` y `-Nombre <etiqueta>` (`REPORTE-DESPLIEGUE.md` apartado 9). Alternativa: Session Manager.
- Certificado: Caddy lo renueva; hay que vigilar la fecha de expiración (23 de febrero de 2027 según el reporte del 25 de noviembre).
- Imágenes de Docker fijadas por digest: subir MariaDB, que está fuera de soporte, es una mejora aparte.
- Nuevo alumno: apartado 11.2.
- Tras restaurar o reconstruir: volver a poner la bandera de apagado si hay una presentación cerca.

## 22. Diagnóstico

| Síntoma | Primer paso | Fuente |
|---|---|---|
| El despliegue termina bien y no cambió nada | Mirar `PLAY RECAP`; `changed=0` con `ok=0` es que no hizo nada. Ansible ignoró `ansible.cfg` | `LEEME-PRIMERO-AR77.md` §8.1 |
| No se entra a `https://lab.aulasremotas.net` tras un arranque | La IP cambió; el DNS tarda hasta unos 5 minutos. Mirar `systemctl list-timers` y `journalctl -u aula-remota-dns.service` | apartado 9 |
| El portal da 502 o `/api/` no responde | `docker ps` (`caddy`, `guacamole_web`, `guacamole_db`, `guacd`), `systemctl status aula-remota-api`, `journalctl -u aula-remota-api` | apartados 6 y 10 |
| Un escritorio no abre | `systemctl status vncserver-<usuario>.service`; la IP privada del compose debe coincidir con `lab_ip_privada` | `docker_stack` comprueba la IP |
| MariaDB no se inicializó | El directorio de datos quedó medio creado: hay que borrar `db_data` | `aulaRemota/ansible/README.md`, sección "Si el dump de Guacamole no se restaura" |
| Alumno bloqueado sin motivo | Cinco fallos de la pareja (IP, usuario) en cinco minutos; esperar 5 minutos; mirar líneas `acceso` con motivo `bloqueado` en `eventos.jsonl` | apartado 10.3 |
| Todos los intentos de acceso se bloquean a la vez | La API cuenta contra la IP de Caddy: la subred de la red `frontal` quedó fuera del rango confiable. Revisar con `docker network ls` y `docker network inspect` y declararla en `api_proxy_confiable` | apartado 6 |
| El laboratorio se apaga a media clase | Falta la bandera; mirar `journalctl -u aula-remota-apagado.service -n 20` | apartado 15 |
| El botón de encender recibe 429 | Concurrencia reservada de la Lambda agotada. Mitigación propuesta, sin aplicar, en `lambda_encendido.tf` | apartado 3.3 |
| La API devuelve 503 con JWT | Falta PyJWT, no hay URL de Supabase en el entorno o Supabase no responde. Se rechaza siempre, nunca se acepta | `roles/api/tasks/main.yml` (comentario de PyJWT), apartado 10.1 |
| `/api/v1/estado` lento o 503 `Servidor ocupado` | Cola de cálculos caros; ver apartado 10.4 | `EstadoCosteTest` |

Los comandos de esta tabla son los nombres de órdenes estándar y de unidades definidas en el repositorio; no se ejecutaron contra la instancia.

## 23. Recuperación de emergencia

Orden de preferencia, de menos a más drástico. Ninguno se probó desde este manual.

1. Entrar sin el puerto 22: Session Manager (`aws ssm start-session`, comando en el output `session_manager_comando`). Requiere credenciales de AWS en el perfil `aula-remota`.
2. Encender la EC2 con Supabase caído o sin la app: `aws ec2 start-instances --instance-ids <id> --region us-east-1` con credenciales de administrador (`ARQUITECTURA-SUPABASE.md` §8, "La vía de emergencia").
3. Un cambio de código de la API salió mal: volver al código anterior y `ansible-playbook site.yml --tags api`. El repositorio `aulaRemota` está versionado; `app_movil` y la raíz no.
4. Un cambio de proxy salió mal: `proxy_activo: npm` y `--tags docker,api` (los datos de NPM se conservan).
5. Cortar a una persona de Supabase de inmediato: `supabase/docs/revocacion.md` (apartado 2, corte inmediato).
6. Cortar a un alumno de Guacamole: `POST /api/v1/expulsar` (bloquea la cuenta y corta la conexión) y `POST /api/v1/readmitir` para deshacerlo.
7. Disco dañado o instancia perdida: `ENTREGA.md` apartado 4. Sin snapshot no hay a dónde volver (apartado 20).
8. Secretos: si alguna credencial aparece en una conversación, se rota, no se documenta (`LEEME-PRIMERO-AR77.md` §5, punto 10). Hay una credencial de AWS pendiente de rotar de la que Angel sabe.

## 24. Lo que quedó sin evidencia

Una fila por cosa, para que quien lea no la dé por hecha.

1. Estado actual de la instancia: salvo lo que comprobó el supervisor tras el despliegue del 4 de diciembre (apartado 21.2), no se consultó. Todo lo demás que figura como "desplegado" viene de documentos con fecha.
2. La política IAM de la Lambda desplegada con Stop y Reboot: el estado local de Terraform lo registra, ningún documento lo confirma contra AWS (apartado 3.3).
3. Un snapshot del volumen: no existe. Política DLM sin aplicar (apartado 20).
4. Un respaldo de MariaDB, de eventos y de avisos: no existe.
5. Una restauración comprobada, de la instancia o de Supabase: ninguna.
6. Un apagado automático real por hora o por inactividad, y un encendido real desde la app.
7. El estado armado o desarmado del apagado: lo comprobó el supervisor el 4 de diciembre (timer activo, bandera puesta; apartado 15.4). Un apagado real sigue sin evidencia (punto 6).
8. Líneas reales de `eventos.jsonl`: se conocen dos del 4 de diciembre (la de la cabecera falsificada y la de API-06, apartados 7 y 8). El resto de las pruebas contra el servidor: no se leyeron.
9. Un evento de cierre de sesión: el código no lo produce.
10. La política numérica de `guacamole-auth-ban` y una captura de un bloqueo.
11. Capturas de consola de AWS (presupuesto, EBS cifrado, Session Manager, CloudWatch): ninguna entre las imágenes del proyecto.
12. Un inicio de sesión correcto contra producción con captura (NUEVO-04).
13. Medición de consumo antes y después de cada ajuste; `MemoryMax=96M` de la API.
14. El tiempo de un despliegue completo.
15. El gasto facturado real.
16. ~~La subred real de la red `frontal` de Docker y su nombre real.~~ Comprobadas el 4 de diciembre: `portal-guacamole_frontal`, `172.20.0.0/16` (apartado 6).
17. Una ejecución del pipeline en GitHub: el workflow no está versionado.
18. La guía para interpretar los resultados del pipeline y para corregir sus fallos: no existe como documento aparte.
19. Cómo se invoca logrotate en la instancia y si `maxsize` actúa dentro del día.
20. ~~Que lo implementado hoy en `api.py`, `Caddyfile.j2` y `roles/api/tasks/main.yml` esté desplegado.~~ Sí lo está desde el 4 de diciembre (apartado 21.2). Sin evidencia en producción quedan la revalidación de sesiones, `ESTADO_PLAZO_SEG` y el bloqueo tras cinco fallos: solo probados en local.
21. La migración 09 en el proyecto real de Supabase y el cierre del puerto 81: no se han hecho; requieren autorización de Angel.

## 25. Discrepancias encontradas entre documentos

Para quien los mantiene. No se corrigieron porque no son de este bloque.

- `aulaRemota/REPORTE-DESPLIEGUE.md` apartado 2 y sección 8 hablan de una Elastic IP; el código, el estado y `DESPLIEGUE.md` dicen que no hay. Su apartado 5.3 marca como "No implementado" cosas que hoy existen en el código: Lambda de encendido, Session Manager, Budgets, pipeline, separación de redes, grupos y observación en Guacamole.
- `aulaRemota/README.md` describe Nginx Proxy Manager como el proxy, dos alumnos y la reserva de puerto 443 con NPM; el código de hoy usa Caddy.
- `aulaRemota/ansible/README.md` menciona `vault.yml` y la clave `ssh-key-ar-desu.pem`, y dice que falta crear el usuario de Guacamole a mano; el inventario real usa `secrets.yml` y `03-roles-permisos.sql.j2` crea el usuario.
- El docstring inicial de `api.py` dice que la instancia es `t3.micro (1 GiB)`; el código y el estado dicen `t3.small`.
- `LEEME-PRIMERO-AR77.md` §8.8 cita `compilar-pruebas.ps1`, que ya no existe en el árbol. Su §7.4 describe el límite de intentos como por IP; el código cuenta por pareja (IP, usuario). Su §7.6 dice que el SQL de Supabase no se ejecutó; hoy hay pruebas ejecutadas en base local y la 08 está aplicada en el proyecto real.
- `ENTREGA.md` apartado 5 llama "persistente" a `apagado_activo: true`; la bandera la gestiona una persona, no Ansible.
- ~~`roles/api/templates/api.env.j2` nombra la red como `aula-remota_frontal`~~ **Corregido el 4 de diciembre**: `compose_dir` es `/home/ubuntu/portal-guacamole` y el compose no fija `name:`, así que la red es `portal-guacamole_frontal`. El comentario de la plantilla ya lo dice bien.
- El comentario de `logrotate-aula-remota.j2` sobre `maxsize` (apartado 12.4).
- NUEVO-12: `AUTORIZACIONES-PENDIENTES.md` §2.2 habla de "rearmar" el apagado automático después de la presentación, como si estuviera desarmado; el timer está activo desde el 25 de noviembre y lo frena solo la bandera (apartado 15.4).
- NUEVO-13: el comentario de `api.py` línea 937 limita a «una identidad de Supabase» los rechazos que se auditan, y la puerta de la línea 2565 incluye también los tokens de servicio; de ahí sale la línea que el propio despliegue deja en `eventos.jsonl` (apartado 21.2). **Sin corregir**, para no romper la igualdad de md5 con el servidor. El comentario del rol, que tampoco avisaba de esa línea, sí se corrigió el 4 de diciembre.
- La ruta del pipeline: la lista de esta tarea lo situaba en `.github/workflows/validar.yml`; está en `aulaRemota/.github/workflows/validar.yml`.

## 26. Tabla de requisitos y dónde se cubren

Filas de "Documentación requerida" de `propuesta-cuatri/requerimientos-nuevos-10mo.md` asignadas a este manual.

| Línea | Qué pide | Apartados de este manual |
|---|---|---|
| 49 | Diagrama de permisos por rol; procedimiento para crear usuarios y asignarlos a grupos | 10.2, 11.1, 11.2 |
| 86 | Formato y esquema de cada tipo de evento, ejemplo de archivo generado, configuración de logrotate | 12.1, 12.2, 12.3, 12.4 y 12.5 (guía de consulta) |
| 123 | Código de la Lambda, política IAM, timer de systemd, lógica de inactividad, costos por escenario | 3.3, 15.2, 15.3, 15.6, 19 |
| 160 | Guía de configuración de Caddy; límites de systemd aplicados | 7, 8.3 |
| 197 | Medidas implementadas con evidencia, Session Manager, bloqueo de `guacamole-auth-ban`, cifrado EBS, diagrama de redes de Docker, procedimiento de verificación | 17.1 a 17.6, 13, 6 |
| 234 | Configuración del pipeline y descripción de cada etapa | 18 |

Las demás partes de esas filas (guía de uso desde la app, capturas del flujo completo, evidencia de restricciones por rol, evidencia de apagado y encendido, mediciones de consumo, captura de zswap y de colord, capturas del presupuesto, guía para interpretar resultados del pipeline) no son de este manual o están declaradas sin evidencia en el apartado 24.
