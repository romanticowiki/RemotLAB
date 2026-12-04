# Respaldo y restauración de la base de Supabase

Hay que separar dos cosas que se confunden con facilidad:

- **Haber creado un respaldo**: existe un fichero con el volcado.
- **Haber comprobado que se puede restaurar**: alguien lo cargó en una base
  limpia y verificó que el resultado sirve.

Un respaldo que nunca se restauró es una esperanza, no un respaldo.

**Estado hoy (4 de diciembre de 2026): no existe ninguno de los dos.** Ningún
comando de este documento se ha ejecutado todavía: requieren la cadena de
conexión de la base real, que no se guarda en ningún fichero del proyecto y que
yo no usé. La tabla del final es donde se anota cada vez que se haga.

---

## 1. Qué se pierde si el proyecto desaparece

El proyecto de Supabase puede borrarse, pausarse por inactividad (plan gratuito,
ver [configurar_auth.md](configurar_auth.md)) o dañarse con un `DROP` en el
editor SQL. Según qué sea:

| Qué | ¿Está en algún fichero? | Cómo se recupera |
|---|---|---|
| Esquema, catálogos (rol `admin`, 12 permisos) | **Sí**: `migrations/` y `consolidado.sql` | Se reaplica sobre una base nueva |
| Cuentas (`auth.users`), contraseñas, correos confirmados | **No** | Respaldo de datos, o volver a crearlas con [primer_administrador.md](primer_administrador.md) y usar «Send password recovery» |
| Qué rol tiene cada cuenta (`usuarios_roles`) | **No** | Respaldo de datos, o volver a asignarlo con `administracion.asignar_rol` |
| `public.auditoria` | **No** | Respaldo de datos. Hoy está casi vacía, ver [auditoria.md](auditoria.md) |
| Ajustes del panel (registro cerrado, MFA, SMTP, claves de firma) | **No** | A mano, siguiendo [configurar_auth.md](configurar_auth.md) |
| Registro real de acciones (JSONL) | **No está en Supabase**: está en la EC2 | Copia aparte, ver [auditoria.md](auditoria.md) |

Con las cuentas actuales (un puñado) la vía de «recrear a mano» es viable. El
respaldo de datos es lo que evita depender de eso.

## 2. Qué respaldar, con qué comando y dónde

Necesitas la CLI de Supabase y la **cadena de conexión directa** de la base
(Panel → Project Settings → Database → Connection string). Contiene la
contraseña de la base: ponla en una variable de entorno de esa sesión, nunca en
un fichero del proyecto ni en el historial compartido.

```powershell
$env:SUPABASE_DB_URL = "<cadena de conexion>"
```

```powershell
supabase db dump --db-url $env:SUPABASE_DB_URL -f respaldo-esquema.sql
```

```powershell
supabase db dump --db-url $env:SUPABASE_DB_URL --data-only -f respaldo-datos-public.sql
```

```powershell
supabase db dump --db-url $env:SUPABASE_DB_URL --data-only --schema auth -f respaldo-datos-auth.sql
```

```powershell
supabase db dump --db-url $env:SUPABASE_DB_URL --role-only -f respaldo-roles.sql
```

Además, copia **la carpeta `supabase/` entera** (migraciones, pruebas, docs) y,
si se puede, el JSONL de la EC2. Hoy `supabase/` no está bajo control de
versiones: vive en un solo disco.

Cosas que no se pueden dar por sabidas y hay que comprobar la primera vez:

- **`respaldo-datos-auth.sql` contiene los hashes de las contraseñas.** Es tan
  secreto como una contraseña. Cífralo (por ejemplo 7-Zip con AES-256 y una
  contraseña larga) antes de moverlo de la máquina.
- La CLI puede excluir por defecto los esquemas que gestiona Supabase; comprueba
  que `respaldo-datos-auth.sql` trae de verdad filas de `auth.users` (abre el
  fichero y busca `COPY "auth"."users"` o `INSERT INTO "auth"."users"`). Si el
  fichero sale vacío, el respaldo de cuentas **no existe** aunque el comando no
  haya dado error.
- El plan gratuito no garantiza copias automáticas ni recuperación a un punto en
  el tiempo. Compruébalo en Panel → Database → Backups antes de fiarte de nada
  que no sea tu propio volcado.

**Dónde se guarda:** fuera del portátil (disco externo o la nube personal) **y
cifrado**. Nunca dentro de `RFD Vistas/`: ahí hay ficheros que no deben subirse
a ningún sitio, y el volcado de `auth` es uno más.

**Cada cuánto:**

1. Antes de cada entrega y de cada demostración.
2. Antes de aplicar cualquier migración al proyecto real.
3. Después de dar de alta o cambiar el rol de una cuenta.

## 3. Cómo se restaura

**Nunca sobre el proyecto en uso.** Se restaura primero en una base de ensayo
(la local con `supabase start`, o un proyecto nuevo y desechable). Solo si el
proyecto real está perdido se restaura en uno nuevo que lo sustituya.

Ensayo en local:

```powershell
cd supabase; npx supabase start
```

```powershell
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f consolidado.sql
```

El consolidado sirve aquí porque la base está vacía. Es el único caso en que se
usa; ver el aviso del [README](../README.md).

Después, los datos, en este orden (las cuentas antes que los perfiles y los
roles, por las claves foráneas):

```powershell
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 --single-transaction -f respaldo-datos-auth.sql
```

```powershell
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 --single-transaction -f respaldo-datos-public.sql
```

Dos cosas que pueden estropear esta carga y que **no se han ensayado**: el
trigger `al_crear_usuario_crear_perfil` crea un perfil al insertar en
`auth.users`, que chocaría con el perfil que trae el volcado de `public`; y el
`consolidado.sql` ya inserta el rol `admin` y los 12 permisos, que el volcado
volvería a traer. Si `ON_ERROR_STOP` aborta por duplicados, la salida correcta es
cargar el volcado de `public` con los datos previos vaciados o con
`--disable-triggers`, y **anotar aquí lo que funcionó**. No improvises sobre el
proyecto real.

Si la restauración de `auth` no sirve, la vía de rescate documentada es crear las
cuentas con [primer_administrador.md](primer_administrador.md), asignar el rol, y
que cada persona use «Send password recovery».

## 4. Qué comprobar después, para saber que sirvió

Sobre la base restaurada. Todas deben cumplirse; si una falla, la restauración
**no** cuenta como comprobada.

| # | Comprobación | Esperado |
|---|---|---|
| 1 | `select clave from public.permisos order by clave;` | Los 12 de [matriz_permisos.md](matriz_permisos.md) |
| 2 | `select count(*) from auth.users;` y `select count(*) from public.perfiles;` | Los mismos números que en el origen |
| 3 | `select * from administracion.estado_cuenta('<correo del admin>');` | `habilitado = true`, `roles = {admin}`, 12 permisos |
| 4 | `select count(*) from public.auditoria;` | El mismo número que en el origen |
| 5 | `psql ... -f supabase/tests/seguridad_rbac.sql` (solo en local) | `TODAS LAS PRUEBAS PASARON` |
| 6 | `POST <url>/rest/v1/rpc/tiene_permiso` con la clave publicable y sin token | 401 o 403, nunca 200 |
| 7 | Iniciar sesión con una cuenta real restaurada (o tras «Send password recovery») | Entra, y `mi_sesion()` devuelve sus roles y permisos |

La comprobación 7 es la que de verdad cuenta: una base que carga sin errores pero
en la que nadie puede entrar no sirve.

## 5. Registro de respaldos y de ensayos

Rellénalo cada vez. La diferencia entre las dos columnas es el sentido de este
documento.

| Fecha | Respaldo creado (quién, dónde, cifrado sí/no) | Restauración **comprobada** (fecha, dónde, comprobaciones 1 a 7, cuánto tardó) |
|---|---|---|
| — | ninguno | ninguna |
