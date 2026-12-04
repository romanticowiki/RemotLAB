# Matriz de permisos — Supabase, fase 1

---

## 1. Permisos del catálogo (12)

Los seis primeros vienen de la migración 07; los seis últimos, de la 08
(`20261204120000_permisos_api.sql`).

| Clave | Nombre | Qué autoriza |
|---|---|---|
| `app.acceder` | Entrar en la aplicación | Permiso mínimo para usar la app. Sin él la sesión se autentica pero no hay acceso. |
| `infraestructura.consultar` | Consultar el estado | Ver si el servidor está encendido, las sesiones y las alertas. |
| `infraestructura.encender` | Encender el servidor | Arrancar la instancia EC2. |
| `infraestructura.apagar` | Apagar el servidor | Detener la instancia. Corta las sesiones abiertas. |
| `infraestructura.reiniciar` | Reiniciar el servidor | Reiniciar la instancia. Corta las sesiones abiertas. |
| `auditoria.consultar` | Consultar la auditoría | Leer el registro de eventos. |
| `escritorios.observar` | Observar escritorios | Ver en vivo el escritorio de una sesión abierta, sin tomar el control. |
| `sesiones.expulsar` | Expulsar sesiones | Cerrar la sesión de un usuario del laboratorio. Destructivo. |
| `sesiones.readmitir` | Readmitir sesiones | Levantar la expulsión de un usuario. |
| `sesiones.congelar` | Congelar sesiones | Pausar los procesos de un usuario sin cerrar su sesión. |
| `sesiones.descongelar` | Descongelar sesiones | Reanudar los procesos de un usuario congelado. |
| `avisos.reconocer` | Reconocer avisos | Marcar un aviso del sistema como visto. |

> **Aviso que importa para la presentación:** que estos permisos existan en la
> base de datos **no** significa que las operaciones estén autorizadas en AWS.
> Quien de verdad decide si la EC2 se apaga es el IAM de la instancia. La API y
> la Lambda consultan esta base (`rpc/mi_sesion`) cuando se activa la
> autenticación por JWT; hasta desplegar ese código, no la consultan.

No hay un permiso por cada lectura a propósito: `GET /api/v1/estado` devuelve
CPU, servicios, sesiones y avisos en una sola respuesta, y cuatro permisos de
lectura no se podrían hacer cumplir por separado. Las lecturas cuelgan todas de
`infraestructura.consultar`. `expulsar` y `readmitir` van separados porque una
es destructiva y la otra es su reparación.

### Mapa de ruta a permiso

Fuente: `ARQUITECTURA-SUPABASE.md`, sección 7. Todo administrador necesita
además `app.acceder`.

| Ruta | Permiso |
|---|---|
| `GET /api/v1/salud` | ninguno (pública) |
| `GET /api/v1/estado`, `/recursos`, `/servicios`, `/sesiones`, `/alertas`, `/avisos` | `infraestructura.consultar` |
| `GET /api/v1/actividad` | `auditoria.consultar` |
| `GET /api/v1/escritorio` | `escritorios.observar` |
| `POST /api/v1/expulsar` | `sesiones.expulsar` |
| `POST /api/v1/readmitir` | `sesiones.readmitir` |
| `POST /api/v1/congelar` | `sesiones.congelar` |
| `POST /api/v1/descongelar` | `sesiones.descongelar` |
| `POST /api/v1/avisos/reconocer` | `avisos.reconocer` |
| Lambda `estado` | `infraestructura.consultar` |
| Lambda `encender` | `infraestructura.encender` |
| Lambda `apagar` | `infraestructura.apagar` |
| Lambda `reiniciar` | `infraestructura.reiniciar` |

---

## 2. Rol × permiso

| Permiso | `admin` |
|---|:---:|
| `app.acceder` | sí |
| `infraestructura.consultar` | sí |
| `infraestructura.encender` | sí |
| `infraestructura.apagar` | sí |
| `infraestructura.reiniciar` | sí |
| `auditoria.consultar` | sí |
| `escritorios.observar` | sí |
| `sesiones.expulsar` | sí |
| `sesiones.readmitir` | sí |
| `sesiones.congelar` | sí |
| `sesiones.descongelar` | sí |
| `avisos.reconocer` | sí |

Un solo rol, con todo. La tabla parece trivial hoy; existe para que añadir
`maestro` o `soporte` mañana sea un `INSERT` y no un rediseño.

Ejemplo de lo que costaría un rol nuevo de solo lectura:

```sql
-- En el editor SQL, como postgres
insert into public.roles (clave, nombre, descripcion)
values ('soporte', 'Soporte', 'Consulta el estado, no toca la infraestructura.');

select administracion.conceder_permiso_a_rol('soporte', 'app.acceder');
select administracion.conceder_permiso_a_rol('soporte', 'infraestructura.consultar');
```

Cero migraciones. Cero cambios en la app.

---

## 3. Cadena de autorización

Las seis condiciones tienen que cumplirse **todas**:

```
1. Hay sesión                        auth.uid() no es null
2. El perfil existe                  hay fila en perfiles
3. El perfil está habilitado         perfiles.habilitado = true
4. Tiene el rol asignado             hay fila en usuarios_roles
5. El rol está habilitado            roles.habilitado = true
6. El permiso está asociado          hay fila en roles_permisos
   y habilitado                      permisos.habilitado = true
```

Hay cuatro interruptores distintos para cortar el acceso, y cada uno sirve para
un caso diferente:

| Interruptor | Alcance | Cuándo se usa |
|---|---|---|
| `perfiles.habilitado = false` | Una persona, todo | Se va de la universidad, o se sospecha de su cuenta. |
| `usuarios_roles` (borrar fila) | Una persona, un rol | Cambia de puesto. |
| `roles.habilitado = false` | Todos los de ese rol | Incidente: ningún administrador puede hacer nada hasta aclararlo. |
| `permisos.habilitado = false` | Todos los roles, una operación | Durante la demostración nadie puede apagar el servidor. |

---

## 4. Quién puede tocar qué tabla

«nada» es literal: ni privilegio de tabla, ni política RLS.

| Tabla | `anon` | `authenticated` | `service_role` |
|---|---|---|---|
| `perfiles` | nada | `SELECT` de su fila; todas si tiene el rol `admin` | todo |
| `roles` | nada | nada | todo |
| `permisos` | nada | nada | todo |
| `usuarios_roles` | nada | nada | todo |
| `roles_permisos` | nada | nada | todo |
| `auditoria` | nada | `SELECT` con `auditoria.consultar` | `INSERT` y `SELECT`; **no** `UPDATE`, `DELETE` ni `TRUNCATE` |

Dos capas dicen lo mismo a propósito:

1. **Privilegios SQL** — se les revocaron a `anon` y `authenticated`. Supabase
   los concede por omisión sobre todo lo nuevo en `public`; hay que quitarlos a
   mano.
2. **RLS** — activada en las seis tablas. Sin política no hay acceso.

RLS no sustituye a los privilegios. Una tabla con RLS y privilegios amplios
queda a merced de que una política esté bien escrita; sin privilegios, ni
siquiera llega ahí.

---

## 5. Funciones: quién puede ejecutarlas

| Función | `anon` | `authenticated` | `service_role` | `postgres` |
|---|:---:|:---:|:---:|:---:|
| `public.usuario_habilitado()` | no | sí | sí | sí |
| `public.tiene_rol(text)` | no | sí | sí | sí |
| `public.tiene_permiso(text)` | no | sí | sí | sí |
| `public.mi_sesion()` | no | sí | sí | sí |
| `public.registrar_evento(...)` | no | sí | sí | sí |
| `public.tocar_actualizado_en()` | no | no | no | sí |
| `public.crear_perfil_nuevo_usuario()` | no | no | no | sí |
| `administracion.*` (11 funciones) | no | no | **no** | sí |

Una función nueva en PostgreSQL concede `EXECUTE` a `PUBLIC` por omisión. En
las migraciones se revoca **antes** de conceder.

**Ojo, y es un agujero que existió:** Supabase, además, concede `EXECUTE`
directamente a `anon` por `ALTER DEFAULT PRIVILEGES`. Ese grant es una entrada
propia, y `revoke ... from public` no la quita. Con solo la migración 07 la
clave anónima podía llamar a `rpc/tiene_permiso` (HTTP 200). La migración 08
hace `revoke all ... from anon` sobre las cinco funciones, y su
`alter default privileges ... from anon` solo cubre el grant directo de `anon`.
La migración 09 quita además el `EXECUTE` por defecto de `PUBLIC` (en global, sin
`in schema`, porque por esquema no podría quitarlo), así que una función nueva
creada por `postgres` ya no nace llamable con la clave anónima.

**Lo que la 09 NO hace:** no cierra `authenticated` ni `service_role`. Supabase
les concede `EXECUTE` sobre toda función nueva de `postgres` en `public` con
entradas propias de `pg_default_acl`, que `revoke ... from public` no toca.
Comprobado en la base local: una función nueva nace con
`proacl = {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}`.
Es decir, **una función nueva SÍ es ejecutable por cualquier usuario con sesión
y por la clave secreta** salvo que su migración haga `revoke execute ... from
authenticated, service_role`. Solo `anon` queda cerrado por defecto.

Otros límites: no cubre las funciones que cree `supabase_admin` (hay que
revisarlas a mano) y no cambia las que ya existen. La prueba C23 comprueba los
tres roles, cada uno con su resultado real.

*Cerrar también `authenticated` y `service_role` por defecto* sería
`alter default privileges for role postgres in schema public revoke execute on
functions from authenticated, service_role`. No está aplicado: afectaría solo a
funciones futuras, pero cualquier migración posterior que cree una función
pensada para la app (o un trigger invocado por la API) y no declare su `grant`
fallaría en ejecución con 42501 en vez de funcionar. Es un cambio de política
que conviene decidir fuera de la semana de la entrega.
La tabla de arriba describe el estado **después** de la 09.

El esquema `administracion` no se expone por la API y además tiene el `USAGE`
revocado a los tres roles. Si alguien lo añadiera por error a la lista de
esquemas expuestos, las funciones seguirían sin poder ejecutarse.

---

## 6. Permisos de la app frente a permisos de otros sistemas

Para que nadie los confunda al leer el código:

| Si quieres cambiar... | Se toca en... | No en... |
|---|---|---|
| Quién entra en la app | Supabase: `perfiles`, `usuarios_roles` | Guacamole |
| Quién puede apagar la EC2 | Supabase: `roles_permisos` **y** el IAM de AWS | Guacamole |
| Qué escritorio ve un alumno | Guacamole (MariaDB en la EC2) | Supabase |
| Quién entra por SSH al servidor | Las claves del host y `usuarios_lab` de Ansible | Supabase |

Un maestro de Guacamole **no** tiene cuenta en Supabase. Las cuentas de
Supabase son las personas que administran el sistema.
