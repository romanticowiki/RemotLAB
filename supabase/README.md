# Supabase — Aula Remota (AR-77), fase 1

Base de datos de **identidad y permisos del administrador** de la app móvil.

Resuelve un círculo que hoy existe: la app valida el acceso contra la API que
corre dentro de la EC2, así que **con la instancia apagada nadie puede entrar
para encenderla**. Supabase Auth autentica por fuera y rompe el círculo.

Esta carpeta es la base de datos. La app, la API y la Lambda ya autorizan contra
ella (ver `../ARQUITECTURA-SUPABASE.md`); aquí solo vive el esquema, sus pruebas
y su operación.

> ## AVISO: NO reejecutes `consolidado.sql` sobre el proyecto en uso
>
> El proyecto real **ya tiene** este esquema aplicado. `consolidado.sql` incluye
> la migración 07, que vuelve a conceder al rol `admin` **cualquier permiso que
> se le haya revocado a mano** (por ejemplo `infraestructura.apagar` antes de una
> demostración, que es justo el freno que propone `docs/revocacion.md`).
> «Idempotente» aquí significa que no duplica filas, **no** que sea inocuo.
>
> - `consolidado.sql` es para una base **vacía o local**.
> - Para un cambio nuevo sobre el proyecto real se aplica **solo la migración
>   nueva**, y solo con autorización de Angel.
> - Antes de tocar nada de la nube, lee **[Estado real](#estado-real)**.

---

## Qué hay aquí

```
supabase/
├── README.md                         <- estás aquí
├── config.toml                       entorno local del CLI
├── consolidado.sql                   GENERADO: todo en un bloque, para el editor SQL
├── .env.example                      plantilla de variables (.env no se versiona)
├── .gitignore
├── migrations/
│   ├── 20261203190100_migracion_inicial.sql              esquema administracion
│   ├── 20261203190200_perfiles_y_rbac.sql                5 tablas + triggers + RLS
│   ├── 20261203190300_auditoria.sql                      registro de solo inserción
│   ├── 20261203190400_funciones_autorizacion.sql         5 funciones SECURITY DEFINER
│   ├── 20261203190500_politicas_rls.sql                  políticas
│   ├── 20261203190600_procedimientos_administracion.sql  11 funciones privilegiadas
│   ├── 20261203190700_datos_iniciales.sql                rol admin + 6 permisos
│   ├── 20261204120000_permisos_api.sql                   08: +6 permisos, revoke de anon
│   └── 20261204130000_cerrar_defecto_y_sesion.sql        09: defecto cerrado a PUBLIC, mi_sesion
├── tests/
│   ├── seguridad_rbac.sql            24 casos de seguridad (C0 a C23), solo en local
│   ├── validar_sql.py                forma del SQL, sin base de datos
│   ├── integracion_anon.py           anon por HTTP contra la base local
│   └── integracion_autorizacion.py   autorizacion de punta a punta, base local
├── docs/
│   ├── arquitectura.md               el diseño y por qué
│   ├── modelo_datos.md               diagrama E-R y diccionario de datos
│   ├── matriz_permisos.md            rol × permiso, y quién toca qué tabla
│   ├── configurar_auth.md            ajustes del panel (los que no van en SQL)
│   ├── primer_administrador.md       alta de la primera cuenta
│   ├── revocacion.md                 cortar el acceso
│   ├── respaldo.md                   respaldo y restauracion de la base
│   └── auditoria.md                  por que public.auditoria esta vacia
└── scripts/
    └── generar-consolidado.ps1       regenera consolidado.sql
```

Seis tablas, cinco funciones para la app, once privilegiadas, dos triggers.

---

## Por dónde empezar

1. Lee **[docs/arquitectura.md](docs/arquitectura.md)** — el problema y las decisiones.
2. Crea el proyecto y ajusta Auth: **[docs/configurar_auth.md](docs/configurar_auth.md)**.
3. Aplica el SQL (abajo).
4. Crea tu cuenta: **[docs/primer_administrador.md](docs/primer_administrador.md)**.

---

## Aplicar el SQL

### Opción A — pegar `consolidado.sql` (solo base vacía o local)

La más rápida, y la que no necesita CLI ni Docker. **Solo para un proyecto nuevo
o una base local.** Sobre el proyecto real, ver el aviso del principio.

1. Panel del proyecto → **SQL Editor** → **New query**.
2. Pega el contenido completo de `consolidado.sql`.
3. **Run**.

Va dentro de una transacción: si algo falla, no queda nada a medias. Es
idempotente (no duplica filas), pero no es inocuo: ver el aviso.

### Aplicar un cambio nuevo al proyecto real (hoy: la migración 09)

La 09 (`migrations/20261204130000_cerrar_defecto_y_sesion.sql`) cierra el
`EXECUTE` por defecto de `PUBLIC` para funciones futuras, hace que `mi_sesion()`
no devuelva roles de una cuenta deshabilitada y pone el aviso en la tabla
`auditoria`. **No está aplicada al proyecto real: necesita autorización.** No toca
roles, permisos ni cuentas, así que reejecutarla no revoca ni concede nada.

Orden recomendado, y solo con el visto bueno de Angel:

1. Guardar antes la salida de `supabase migration list` (ver «Estado real»). Si
   la nube no tiene registradas las migraciones 01 a 08, **no usar
   `supabase db push`** (intentaría aplicarlas todas otra vez); pegar solo el
   fichero de la 09 en el SQL Editor.
2. Hacer un respaldo (`docs/respaldo.md`).
3. Aplicar **solo** el fichero de la 09.
4. Comprobar que `anon` sigue sin entrar: `POST <url>/rest/v1/rpc/tiene_permiso`
   con la clave publicable y **sin** token de usuario debe devolver 401 o 403,
   no 200.
5. Comprobar `mi_sesion()` con la cuenta real: habilitada, rol `admin`, 12
   permisos.

### Opción B — con el CLI de Supabase

Para validar en local antes de tocar la nube. Necesita Docker Desktop
**arrancado**. Si `docker ps` dice que no encuentra el motor, no está corriendo
y nada de lo que sigue funciona.

```powershell
npm install -g supabase
```

```powershell
supabase start
```

```powershell
supabase db reset
```

`db reset` recrea la base local y aplica las nueve migraciones en orden. Es la
prueba de que funcionan sobre una base nueva.

Subir migraciones a la nube con `supabase db push` es una operación sobre el
proyecto real: solo con autorización y después de revisar `supabase migration
list` (ver «Estado real»). No es parte de la validación local.

---

## Pruebas de seguridad

```powershell
psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -v ON_ERROR_STOP=1 -f tests/seguridad_rbac.sql
```

24 casos (C0 a C23). Una línea `OK` por caso y, al final, `TODAS LAS PRUEBAS PASARON`.

Las pruebas cambian a los roles `anon` y `authenticated` con `SET LOCAL ROLE`.
Correr como `postgres` no probaría casi nada: es el dueño, se salta RLS y tiene
todos los permisos.

Todo va dentro de una transacción que acaba en `ROLLBACK`: al terminar no queda
nada. Aun así, **ejecútalas solo contra la base local o una rama**, nunca
contra el proyecto de producción.

Casos cubiertos:

| | Caso | Esperado |
|---|---|---|
| C0 | Identidad nueva | Perfil deshabilitado, sin rol |
| C1 | Sin sesión | Denegado |
| C2 | Autenticado sin perfil | Denegado |
| C3 | Habilitado sin rol | Cero permisos |
| C4 | Admin habilitado | El conjunto exacto de 12 permisos, y nada más |
| C5 | Cuenta deshabilitada | Denegado aunque conserve el rol |
| C6 | Rol deshabilitado | Denegado |
| C7 | Permiso deshabilitado | Denegado, y solo ese |
| C8 | Permiso retirado del rol | Denegado |
| C9 | `anon` | Sin acceso a ninguna de las 6 tablas |
| C10 | Admin autenticado | Ve `perfiles`, no ve los catálogos |
| C11 | Intenta asignarse un rol | Denegado |
| C12 | Intenta concederse un permiso | Denegado |
| C13 | Intenta habilitarse a sí mismo | Denegado |
| C14 | Intenta falsificar, alterar o borrar auditoría | Denegado |
| C15 | `registrar_evento()` | Sella actor y correo desde el JWT |
| C16 | Auditoría con y sin `auditoria.consultar` | Ve / 0 filas |
| C17 | Usuario sin rol admin | Solo su fila de `perfiles` |
| C18 | Esquema `administracion` | Inalcanzable desde la API |
| C19 | EC2 apagada | Ninguna función sale a la red |
| C20 | `anon` | Sin `EXECUTE` sobre las 5 funciones públicas |
| C21 | Catálogo | Catálogo y rol `admin` son exactamente los 12 permisos |
| C22 | `mi_sesion()` | Habilitada: su rol y los 12 permisos. Deshabilitada: fila con `habilitado = false` y roles y permisos vacíos |
| C23 | Función nueva en `public` | Ni `anon` ni `PUBLIC` pueden ejecutarla |

---

## Estado real

Última revisión: 4 de diciembre de 2026. Cada fila dice **de dónde sale** el dato:
lo que se volvió a comprobar hoy y lo que se toma de los documentos del 4 de
diciembre (`../INFORME-SEGURIDAD-SUPABASE.md` §4 y §4 bis).

### Migraciones

| Migración | Base local nueva | Proyecto real |
|---|---|---|
| 01 a 07 | Aplicadas limpias el 4 de diciembre (según el informe) | Aplicadas **antes** del 4 de diciembre. La fecha exacta y el modo (editor SQL o CLI) **no constan en ningún fichero** |
| 08 `permisos_api` | Aplicada limpia el 4 de diciembre (según el informe) | **Aplicada el 4 de diciembre** (según el informe: las cinco funciones públicas devuelven 401 con 42501 a `anon`; antes devolvían 200). Cómo se aplicó **no consta** |
| 09 `cerrar_defecto_y_sesion` | **Aplicada a la base local ya existente** el 4 de diciembre, encima de las 8 anteriores (no desde una base recién creada con `db reset`: eso no se hizo) | **No aplicada.** Pendiente de autorización |

### Pruebas

| Qué | Estado |
|---|---|
| Forma del SQL (ASCII, comillas, `$$`, paréntesis, `consolidado.sql` = concatenación exacta de las 9 migraciones) | Comprobado hoy con `python -I tests/validar_sql.py`: CORRECTO. Es mecánico: **no ejecuta SQL** |
| `seguridad_rbac.sql`, casos C0 a C21 | Pasaron en la base local el 4 de diciembre (según el informe), con las 8 primeras migraciones |
| `seguridad_rbac.sql` completo, C0 a C23 | **Ejecutado el 4 de diciembre contra la base local con la 09 aplicada: `TODAS LAS PRUEBAS PASARON (24 casos)`.** Antes de aplicar la 09, la misma prueba abortó en C22 con `la cuenta deshabilitada recibio roles: {admin}`: los casos nuevos detectan el fallo que corrige la migración |
| `integracion_autorizacion.py`, `integracion_anon.py` | Ejecutados el 4 de diciembre contra la base local con la 09: `TODO OK` y `el agujero era real y la migracion 08 lo cierra`. `anon` quedó cerrado al terminar |
| Comprobación de que `alter default privileges ... in schema public revoke ... from public` no sirve | Hecha en una transacción local con rollback: con solo `in schema`, `anon` pudo ejecutar la función nueva; con la sentencia global de la 09, no. Por eso la 09 no lleva `in schema` |

### Lo que sigue pendiente

1. **Guardar la salida de `supabase migration list`.** Es lo único que dice qué
   migraciones tiene registradas la nube. Si las 01 a 08 entraron pegando SQL en
   el editor, el historial del CLI está vacío y un `supabase db push` intentaría
   aplicarlas todas otra vez. No hay ninguna salida guardada en el árbol y
   `.temp/` no tiene `project-ref`, así que no hay rastro local de un enlace con
   el proyecto. Lo ejecuta Angel (necesita `supabase link` al proyecto real) y
   pega el resultado en `docs/historial-migraciones.md`, con la fecha. Si salen
   desfasadas, se registran con `supabase migration repair --status applied
   <versión>` **sin** reaplicar nada.
2. **Aplicar la 09 al proyecto real** (C22 y C23 ya pasan en local).
3. **Ensayar una restauración** (`docs/respaldo.md`): hoy no hay ni respaldo ni
   restauración comprobada.
4. Cambiar la contraseña del administrador en Supabase y entrar desde el
   teléfono con ella (hallazgo SUP-01, fuera de esta carpeta).

---

## Convenciones

- **Los ficheros SQL van sin acentos** a propósito: se pegan en el editor SQL y
  pasan por portapapeles, donde el UTF-8 se rompe con facilidad. Es la misma
  regla que sigue `secrets.example.yml`. La documentación de `docs/` sí los
  lleva.
- Nombres en español y `snake_case`, igual que el resto del proyecto.
- `consolidado.sql` **se genera**, no se edita. La fuente de verdad es
  `migrations/`. Tras cambiar una migración:

```powershell
.\scripts\generar-consolidado.ps1
```

---

## Esto solo funciona en Supabase

El SQL usa `auth.uid()`, `auth.jwt()`, `auth.users` y los roles `anon`,
`authenticated` y `service_role`. En un PostgreSQL pelado no se aplica.

---

## Documento del que esto es un trozo

`../DISENO-SUPABASE.md` tiene el diseño general: espejo de recursos de la EC2,
notificaciones, los cuatro estados de interfaz y el plan de integración por
fases. Esta carpeta es **solo la fase 1**: la identidad del administrador.
