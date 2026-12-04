# Modelo de datos — Supabase, fase 1

Seis tablas propias, más `auth.users`, que la administra Supabase y nosotros no
tocamos.

---

## 1. Diagrama entidad-relación

```mermaid
erDiagram
    auth_users ||--|| perfiles : "misma id"
    perfiles ||--o{ usuarios_roles : "tiene"
    roles ||--o{ usuarios_roles : "asignado a"
    roles ||--o{ roles_permisos : "concede"
    permisos ||--o{ roles_permisos : "concedido por"
    perfiles ||--o{ auditoria : "causó"
    perfiles ||--o{ usuarios_roles : "asignó"

    auth_users {
        uuid id PK "lo administra Supabase Auth"
        text email
        text encrypted_password "NUNCA lo copiamos"
        timestamptz email_confirmed_at
    }
    perfiles {
        uuid id PK_FK "= auth.users.id"
        text nombre_completo
        boolean habilitado "arranca en false"
        timestamptz creado_en
        timestamptz actualizado_en
    }
    roles {
        uuid id PK
        text clave UK "admin"
        text nombre
        text descripcion
        boolean habilitado
        timestamptz creado_en
    }
    permisos {
        uuid id PK
        text clave UK "dominio.accion"
        text nombre
        text descripcion
        boolean habilitado
        timestamptz creado_en
    }
    usuarios_roles {
        uuid usuario_id PK_FK
        uuid rol_id PK_FK
        timestamptz asignado_en
        uuid asignado_por FK "nunca él mismo"
    }
    roles_permisos {
        uuid rol_id PK_FK
        uuid permiso_id PK_FK
        timestamptz creado_en
    }
    auditoria {
        uuid id PK
        uuid actor_id FK "= auth.uid(), no lo pone el cliente"
        text actor_correo "copia del JWT"
        text accion
        text recurso
        text resultado "ok|denegado|error"
        jsonb detalles
        text solicitud_id
        timestamptz creado_en
    }
```

En texto, por si el diagrama no se dibuja:

```
auth.users (Supabase)
    |  1:1, misma id
perfiles
    |                        \
    | 1:N                     \ 1:N  (actor de un evento)
usuarios_roles  N:1  roles     auditoria
                       |
                       | 1:N
                  roles_permisos  N:1  permisos
```

---

## 2. Diccionario de datos

### 2.1 `perfiles`

Datos de aplicación de un usuario autenticado. La identidad y la contraseña
viven en `auth.users`; aquí solo está lo que Supabase Auth no sabe.

| Columna | Tipo | Nulo | Por omisión | Descripción |
|---|---|---|---|---|
| `id` | `uuid` | no | — | PK y FK a `auth.users(id)`, `ON DELETE CASCADE`. Si se borra la identidad, se borra el perfil. |
| `nombre_completo` | `text` | sí | `null` | Nombre para mostrar. Lo rellena el trigger desde `raw_user_meta_data`. No puede ser cadena vacía. |
| `habilitado` | `boolean` | no | `false` | Interruptor de acceso. En `false` se niega todo aunque el JWT siga válido. |
| `creado_en` | `timestamptz` | no | `now()` | |
| `actualizado_en` | `timestamptz` | no | `now()` | Lo mantiene el trigger `perfiles_tocar_actualizado_en`. |

Restricciones: `perfiles_nombre_no_vacio`.

**`habilitado = false` por omisión es la pieza central.** Crear una identidad en
Supabase Auth no da acceso a nada.

### 2.2 `roles`

| Columna | Tipo | Nulo | Por omisión | Descripción |
|---|---|---|---|---|
| `id` | `uuid` | no | `gen_random_uuid()` | |
| `clave` | `text` | no | — | Única. Lo que usa el código: `admin`. Formato `^[a-z][a-z0-9_]{1,30}$`. |
| `nombre` | `text` | no | — | Nombre visible. No vacío. |
| `descripcion` | `text` | sí | `null` | |
| `habilitado` | `boolean` | no | `true` | En `false`, todos los usuarios de ese rol pierden los permisos de golpe. |
| `creado_en` | `timestamptz` | no | `now()` | |

### 2.3 `permisos`

| Columna | Tipo | Nulo | Por omisión | Descripción |
|---|---|---|---|---|
| `id` | `uuid` | no | `gen_random_uuid()` | |
| `clave` | `text` | no | — | Única. Formato `dominio.accion`, impuesto por restricción. |
| `nombre` | `text` | no | — | No vacío. |
| `descripcion` | `text` | sí | `null` | |
| `habilitado` | `boolean` | no | `true` | En `false`, el permiso se niega a todo el mundo sin tocar los roles. |
| `creado_en` | `timestamptz` | no | `now()` | |

**Que un permiso exista aquí no significa que la operación esté implementada ni
autorizada en AWS.**

### 2.4 `usuarios_roles`

| Columna | Tipo | Nulo | Por omisión | Descripción |
|---|---|---|---|---|
| `usuario_id` | `uuid` | no | — | PK compuesta. FK a `perfiles(id)`, `ON DELETE CASCADE`. |
| `rol_id` | `uuid` | no | — | PK compuesta. FK a `roles(id)`, `ON DELETE RESTRICT`: no se borra un rol que alguien tenga. |
| `asignado_en` | `timestamptz` | no | `now()` | |
| `asignado_por` | `uuid` | sí | `null` | FK a `perfiles(id)`, `ON DELETE SET NULL`. `null` = lo hizo un operador desde el editor SQL. |

Restricciones: `usuarios_roles_sin_autoasignacion` — `asignado_por <> usuario_id`.

Lo que esa restricción **no** evita: que dos administradores se asignen el rol
el uno al otro. Eso no lo impide ninguna base de datos; lo detecta la auditoría.

### 2.5 `roles_permisos`

| Columna | Tipo | Nulo | Por omisión | Descripción |
|---|---|---|---|---|
| `rol_id` | `uuid` | no | — | PK compuesta. FK a `roles(id)`, `ON DELETE CASCADE`. |
| `permiso_id` | `uuid` | no | — | PK compuesta. FK a `permisos(id)`, `ON DELETE CASCADE`. |
| `creado_en` | `timestamptz` | no | `now()` | |

### 2.6 `auditoria`

| Columna | Tipo | Nulo | Por omisión | Descripción |
|---|---|---|---|---|
| `id` | `uuid` | no | `gen_random_uuid()` | |
| `actor_id` | `uuid` | sí | — | FK a `perfiles(id)`, `ON DELETE SET NULL`. Lo pone `auth.uid()`, no el cliente. `null` en operaciones privilegiadas. |
| `actor_correo` | `text` | sí | `null` | Copia del correo del JWT en el momento del evento. Duplicado a propósito: si se borra la cuenta, la fila no pierde a quien la causó. |
| `accion` | `text` | no | — | No vacía. Ej. `administracion.asignar_rol`. |
| `recurso` | `text` | sí | `null` | Ej. `perfiles/<uuid>`. |
| `resultado` | `text` | no | `'ok'` | Solo `ok`, `denegado` o `error`. |
| `detalles` | `jsonb` | no | `'{}'` | Objeto JSON. Nunca contraseñas, tokens ni claves. |
| `solicitud_id` | `text` | sí | `null` | Para correlacionar con los registros de la API o de Lambda. |
| `creado_en` | `timestamptz` | no | `now()` | |

---

## 3. Índices y por qué existe cada uno

| Índice | Tabla | Para qué |
|---|---|---|
| PK `(id)` | `perfiles` | Toda comprobación de permiso busca por `auth.uid()`. |
| PK `(usuario_id, rol_id)` | `usuarios_roles` | La búsqueda de cada comprobación de permiso. |
| `usuarios_roles_rol_id_idx` | `usuarios_roles` | «Quién tiene el rol admin», y el `ON DELETE RESTRICT` de `roles`. Sin él, borrar un rol recorre la tabla entera. |
| `usuarios_roles_asignado_por_idx` | `usuarios_roles` | El `ON DELETE SET NULL` al borrar un perfil. |
| PK `(rol_id, permiso_id)` | `roles_permisos` | El salto rol → permisos. |
| `roles_permisos_permiso_id_idx` | `roles_permisos` | El sentido inverso y los borrados en cascada desde `permisos`. |
| `auditoria_creado_en_idx` | `auditoria` | «Los últimos N eventos». |
| `auditoria_actor_id_idx` | `auditoria` | «Los últimos N de esta persona». |
| Únicos en `clave` | `roles`, `permisos` | Las funciones buscan por clave, no por UUID. |

No hay más. Con siete cuentas, un índice que no se usa es peso muerto que hay
que mantener en cada escritura.

---

## 4. Funciones

### 4.1 Para la aplicación (esquema `public`)

| Función | Devuelve | Quién la ejecuta | Qué hace |
|---|---|---|---|
| `usuario_habilitado()` | `boolean` | `authenticated`, `service_role` | La cuenta de quien llama existe y está habilitada. |
| `tiene_rol(clave_rol)` | `boolean` | `authenticated`, `service_role` | Rol asignado **y** habilitado, con la cuenta habilitada. |
| `tiene_permiso(clave_permiso)` | `boolean` | `authenticated`, `service_role` | La cadena completa de autorización. |
| `mi_sesion()` | fila | `authenticated`, `service_role` | Perfil, roles y permisos efectivos en una sola llamada. Cero filas = sin acceso. |
| `registrar_evento(...)` | `uuid` | `authenticated`, `service_role` | Inserta en `auditoria` sellando la identidad. Exige `app.acceder`. |

Todas son `SECURITY DEFINER` con `SET search_path = ''`. Las razones están en
el encabezado de `migrations/20261203190400_funciones_autorizacion.sql`:
evitar la recursión de políticas y no tener que exponer los catálogos.

Ninguna acepta un id de usuario como parámetro. La identidad sale siempre de
`auth.uid()`.

### 4.2 Privilegiadas (esquema `administracion`)

Solo las ejecuta `postgres`: el editor SQL del panel o una conexión directa.
Ni la app, ni `anon`, ni `authenticated`, ni `service_role`.

| Función | Qué hace |
|---|---|
| `buscar_identidad(correo)` | UUID de `auth.users` por correo. Falla con mensaje claro si no existe. |
| `crear_perfil_si_falta(id)` | Crea el perfil deshabilitado si no existe (cuentas creadas antes del trigger). |
| `anotar(...)` | Apunta en `auditoria` una operación privilegiada. |
| `habilitar_cuenta(correo, bool)` | Corte o alta de acceso inmediatos. |
| `asignar_rol(correo, rol)` | Asigna un rol. `asignado_por` queda en `null`. |
| `retirar_rol(correo, rol)` | Retira un rol. Avisa si no lo tenía. |
| `conceder_permiso_a_rol(rol, permiso)` | Añade un permiso al rol. |
| `revocar_permiso_de_rol(rol, permiso)` | Lo quita. Efecto inmediato para todos. |
| `habilitar_rol(rol, bool)` | Freno de emergencia para un rol entero. |
| `habilitar_permiso(permiso, bool)` | Freno de emergencia para una operación. |
| `estado_cuenta(correo)` | Radiografía: perfil, habilitado, correo confirmado, factores MFA, roles y permisos. |

### 4.3 Triggers

| Trigger | Tabla | Qué hace |
|---|---|---|
| `al_crear_usuario_crear_perfil` | `auth.users` | Al insertar una identidad crea el perfil **sin privilegios**. |
| `perfiles_tocar_actualizado_en` | `perfiles` | Mantiene `actualizado_en`. |

---

## 5. Lo que deliberadamente no está

| Lo que no hay | Por qué |
|---|---|
| Tabla de contraseñas | Las guarda `auth.users`. Copiarlas sería el peor error posible. |
| `permisos_excepcion` | Con un solo rol no aporta nada. Ampliación futura. |
| Tabla de sesiones propia | Las lleva Supabase Auth. |
| Jerarquía de roles (rol que hereda de otro) | Con un rol no hay nada que heredar. |
| Métricas, histórico de CPU, espejo de sesiones | Fuera del alcance de esta fase. |
| Usuarios de Guacamole | Otro ámbito de autorización. Ver [arquitectura.md](arquitectura.md) §2. |
| Política de `UPDATE` sobre `perfiles` | Nadie edita su perfil. Si algún día hace falta, se hace con permiso por columna: está escrito y comentado en la migración 05. |
