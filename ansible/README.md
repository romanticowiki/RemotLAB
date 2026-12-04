# AulaRemota — configuración de la instancia con Ansible

Reconstruir el laboratorio entero son dos comandos:

```bash
terraform apply
cd ansible && ansible-playbook site.yml
```

Todo lo que quede fuera de esos dos comandos es deuda técnica. Lo único que
sigue siendo manual, a propósito, está al final de este fichero.

## Requisitos del nodo de control

- Ansible (probado con ansible-core 2.21), la clave `~/.ssh/ssh-key-ar-desu.pem`
- La contraseña de Vault en `~/.vault-aularemota` (modo 600). **Haz copia**: sin
  ella, `inventory/group_vars/lab/vault.yml` y el dump de Guacamole son
  ilegibles y el laboratorio no se puede reconstruir.
- Que `admin_cidr` en `terraform.tfvars` sea tu IP pública actual, o el puerto
  22 no se abre: `curl -4 ifconfig.me`

## Estructura

| Ruta | Qué hay |
|---|---|
| `inventory/hosts.yml` | El host, por **nombre DNS**. La IP pública cambia en cada reconstrucción, el nombre no |
| `inventory/group_vars/lab/main.yml` | **La fuente de verdad**: el mapeo usuario → display → puertos, y los digests de las imágenes |
| `inventory/group_vars/lab/vault.yml` | Secretos, cifrado |
| `roles/base` | apt, XFCE, TigerVNC, purga de bloqueos de pantalla, modo texto, swap |
| `roles/dns_dinamico` | IMDSv2 + Cloudflare: corrige el registro A tras cada stop/start |
| `roles/tuning_host` | Rotación global de logs, BBR y prueba controlada de zswap |
| `roles/usuarios` | Usuarios POSIX, grupo compartido, homes a 0750 |
| `roles/compartido` | `/home/Laboratorio_Compartido` con `reparto/` y `entregas/` |
| `roles/gns3` | PPA, pre-seed de debconf, grupos del kernel, config por usuario |
| `roles/vnc` | xstartup, contraseñas, xfconf, colord y límites por sesión |
| `roles/docker_stack` | Guacamole, guacd, MariaDB, redes frontal/interna y auth-ban |
| `roles/caddy` | Caddyfile, validación y conmutación segura NPM/Caddy |
| `playbooks/backup-npm.yml` | Respalda el certificado y el proxy host de NPM |

## DNS dinámico de Cloudflare

La instancia no necesita Elastic IP. AWS le asigna una IPv4 pública efímera y
el rol `dns_dinamico` mantiene `lab.aulasremotas.net` sincronizado:

1. Crea en Cloudflare un API Token limitado a la zona `aulasremotas.net`, con
   permiso **DNS Write**. No uses la Global API Key.
2. Guárdalo únicamente en el fichero ignorado
   `inventory/group_vars/lab/secrets.yml`:

   ```yaml
   cloudflare_api_token: "TOKEN_REAL"
   ```

3. Mientras la EIP todavía está asociada, despliega y prueba el rol:

   ```bash
   ansible-playbook site.yml --tags dns
   systemctl status aula-remota-dns.timer
   journalctl -u aula-remota-dns.service --no-pager -n 20
   ```

El servicio usa IMDSv2, fuerza un único registro A en modo DNS-only con TTL de
60 segundos y no imprime el token. Corre 30 segundos después del arranque y
cada cinco minutos; si la IP no cambió, no modifica Cloudflare.

`group_vars/` vive junto al **inventario**, no junto a `site.yml`: así lo cargan
también los playbooks de `playbooks/`, que están a otra profundidad.

## Añadir un alumno

Se toca **un solo sitio**, `inventory/group_vars/lab/main.yml`: una entrada más
en `usuarios_lab` con su display y sus rangos sin solapar (el playbook aborta si
se solapan), y su contraseña en `vault.yml`. Todo lo demás sale por loops.

Falta el paso de Guacamole: hay que crear la conexión y el usuario en el portal,
porque la autenticación se restaura desde un dump y no desde una declaración.

## Verificación por fases

```bash
# Fase 0 — conectividad
ansible all -m ping                                   # => pong

# Fase 1 — base del SO
ansible-playbook site.yml --tags base,tuning
ansible-playbook site.yml --tags base,tuning -e hacer_upgrade=false   # 2a vez: changed=0
ansible lab -a 'systemctl get-default'                # multi-user.target

# Fase 2 — usuarios y escritorios. El reinicio es el único test real.
ansible-playbook site.yml --tags usuarios,compartido,vnc
ansible lab -b -m reboot
ansible lab -b -a 'ss -tulpn' | grep 590              # 5902..5905 vuelven solos
ansible lab -b -a 'ls -ld /home/Laboratorio_Compartido/reparto /home/Laboratorio_Compartido/entregas'

# Fase 3 — el portal y el proxy elegido
ansible-playbook site.yml --tags docker,api
ssh -i ~/.ssh/ssh-key-ar-desu.pem -L 8080:127.0.0.1:8080 ubuntu@lab-demo.aularemota.net
#   navegador -> http://localhost:8080/guacamole -> guacadmin / guacadmin

# Fase 4 — GNS3
ansible-playbook site.yml --tags gns3
ansible lab -b -a 'id alumno1'                        # ubridge,wireshark,kvm,libvirt
ansible lab -b -a 'ss -tulpn' | grep -E '308[1-4]'

# Fase 5 — respaldo del certificado de NPM, si NPM sigue activo
ansible-playbook playbooks/backup-npm.yml
ansible-vault encrypt files/npm-state.tar.gz
```

La validación local que no necesita servidor ni secretos es:

```bash
python3 tests/validar_optimizacion.py
ansible-playbook -i 'localhost,' --syntax-check site.yml
```

## Cambio de NPM a Caddy

`proxy_activo: npm` es el valor inicial. Ambos servicios siguen declarados,
pero Compose arranca un solo perfil y solo ese servicio publica 80/443. Los
datos y certificados de NPM no se borran.

1. Con NPM activo, ejecuta `ansible-playbook playbooks/backup-npm.yml`.
   Debe existir `files/npm-state.tar.gz`, no vacío y de menos de 24 horas
   (`caddy_npm_backup_max_age_seconds: 86400`). El rol lo exige siempre que
   exista el contenedor de NPM, aunque esté detenido o Caddy ya esté activo:
   sus certificados y `database.sqlite` siguen siendo estado recuperable.
2. Cambia `proxy_activo: caddy`, conserva `caddy_acme_staging: true` y ejecuta
   `ansible-playbook site.yml --tags docker,api`.
3. Valida DNS, HTTPS de staging, login, WebSocket y apertura de un escritorio.
   El navegador no confiará en el certificado de pruebas; es lo esperado.
4. Cambia `caddy_acme_staging: false` y repite para emitir el certificado real.

Para volver a NPM, cambia `proxy_activo: npm` y relanza `--tags docker,api`.
`--tags docker` incluye el rol del proxy; `--tags caddy` permite ejecutarlo solo
si el Compose ya refleja el proxy seleccionado. Con NPM, no se ejecuta el
contenedor de validación de Caddy. El rol valida el Caddyfile antes de detener
el proxy anterior y conserva los datos de NPM para rollback.

La prueba temporal de zswap es opcional: si el kernel la rechaza o los valores
efectivos no coinciden, se informa y continúa el despliegue del laboratorio.
Ese resultado no sirve como medición válida de la optimización. Solicitar
`zswap_persistente: true` mantiene la comprobación obligatoria de los cuatro
parámetros efectivos antes de escribir GRUB.

## Manual a propósito

1. **Si se mantiene NPM**, emitir el certificado la primera vez en su interfaz
   (puerto 81):
   proxy host `lab-demo.aularemota.net` → `http` → `guacamole_web:8080`,
   WebSockets **ON**, Cache Assets ON, Block Common Exploits ON, HTTP/2 OFF,
   y luego SSL → Let's Encrypt → **Force SSL ON**.
   Después, `playbooks/backup-npm.yml` lo respalda y ya viaja solo.
2. **Cambiar las contraseñas iniciales** de admin de NPM y de `guacadmin`
   (`guacadmin`/`guacadmin` por defecto).

## Cosas que parecen errores y no lo son

- **`-localhost no` en las sesiones VNC.** guacd corre en un contenedor, así que
  su `127.0.0.1` es el del contenedor. VNC tiene que escuchar en la interfaz de
  red. Ponerlo en `yes` rompe el laboratorio. Es seguro porque el security group
  no expone 5902-5905 a internet.
- **El error de `xkbcomp`** al arrancar una sesión por primera vez.
- **El display `:1` sin usar.** El dump de Guacamole apunta a 5902-5905;
  renumerar obligaría a editarlo. El usuario `ubuntu` no tiene sesión gráfica.
- **`force: false`** en `gns3_server.conf` y en los XML de xfconf: esos ficheros
  los reescriben sus propios programas al cerrarse. Ansible los siembra una vez.
  Si cambias esas plantillas, hay que borrar el fichero en el host para que se
  vuelvan a aplicar.

## Si el dump de Guacamole no se restaura

El playbook lo detecta y aborta (`Abortar si el dump no llego a restaurarse`),
pero conviene entender por qué pasa, porque el arreglo tiene dos partes.

MariaDB solo ejecuta los scripts de `/docker-entrypoint-initdb.d` **cuando el
directorio de datos está vacío**. Ese guard es lo que impide que relanzar el
playbook pise los cambios hechos a mano en Guacamole. Pero tiene una cara b: si
el script falla la primera vez, el datadir se queda ya inicializado y a partir
de ahí el init se salta en todos los arranques siguientes, sin volver a avisar.

Así que corregir la causa no basta; hay que borrar el datadir:

```bash
ansible lab -m shell -a "cd /home/ubuntu/portal-guacamole && docker compose down && rm -rf db_data"
ansible-playbook site.yml --tags docker
```

La causa más habitual es de permisos. `mysqld` corre dentro del contenedor como
`uid 999`, así que el `.sql` tiene que ser suyo; si se queda en `ubuntu:ubuntu`
con modo 0640, el entrypoint falla con `Permission denied`. Se ve con:

```bash
ansible lab -m shell -a "docker logs guacamole_db | grep -i denied"
```

## Deuda técnica conocida

1. Las contraseñas de VNC son el nombre del usuario, porque vienen fijadas por
   el dump. Un alumno puede hacer `vncviewer 10.0.77.58:5903` desde su propio
   escritorio y entrar en el de otro. Se arregla convirtiendo el `.sql` en
   plantilla con cuatro placeholders.
2. `mariadb:10.5` está fuera de soporte. Fijada por digest, así que es estable.
3. `maestro1` no tiene permiso *Administer system*: no puede monitorizar las
   sesiones activas de los alumnos.
4. El dump arrastra 17 conexiones huérfanas y ~62 KB de historial de sesiones.
