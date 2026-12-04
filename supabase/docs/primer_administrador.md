# Crear el primer administrador

No hay contraseña por omisión, ni cuenta de ejemplo, ni usuario `admin/admin`
en ninguna migración. La primera cuenta se crea a mano, y por eso hace falta
este documento.

**Antes de empezar**, las migraciones tienen que estar aplicadas
(ver [el README](../README.md)) y el registro público cerrado
(ver [configurar_auth.md](configurar_auth.md) §2).

---

## Paso 1 — Crear la identidad en Supabase Auth

**Authentication → Users → Add user → Create new user**

| Campo | Valor |
|---|---|
| Email | el correo **institucional real** de la persona |
| Password | la escribe **la persona**, o se genera y se le entrega por un canal privado |
| Auto Confirm User | encendido, si no quieres esperar al correo de confirmación |

Tres cosas que no hay que hacer:

- **No** uses un correo inventado tipo `admin@aularemota.local`. La
  recuperación de contraseña va por correo: con una dirección falsa, una
  contraseña olvidada es una cuenta perdida.
- **No** escribas la contraseña en un documento, ni en el chat, ni en un
  fichero del repositorio. Si la generas tú, entrégala por un canal privado y
  que la persona la cambie al entrar.
- **No** reutilices la contraseña de Guacamole, ni la de Linux, ni la de VNC.
  Son cuatro sistemas distintos.

Si quieres que el nombre aparezca solo en la app, en **User Metadata** pon:

```json
{ "nombre_completo": "Angel Ramirez" }
```

El trigger lo copia a `perfiles.nombre_completo`. Si no lo pones, se queda
vacío y no pasa nada: se puede rellenar después.

---

## Paso 2 — Comprobar que el perfil se creó solo

**SQL Editor**:

```sql
select * from administracion.estado_cuenta('nombre.apellido@uteq.edu.mx');
```

Esperado en este punto:

| Columna | Valor |
|---|---|
| `usuario_id` | un UUID |
| `tiene_perfil` | `true` |
| `habilitado` | **`false`** |
| `roles` | `{}` |
| `permisos` | `{}` |

**Que `habilitado` salga en `false` es correcto.** Es el diseño: crear una
identidad no da acceso a nada.

Si `tiene_perfil` sale `false`, la cuenta se creó antes de instalar el trigger.
No es un problema: el paso 3 crea el perfil que falta.

---

## Paso 3 — Asignar el rol y habilitar la cuenta

```sql
select administracion.asignar_rol('nombre.apellido@uteq.edu.mx', 'admin');
select administracion.habilitar_cuenta('nombre.apellido@uteq.edu.mx', true);
```

Cada una devuelve una línea de texto diciendo lo que hizo. Si el correo no
existe, falla con un mensaje claro en vez de no hacer nada en silencio.

El orden no importa, pero asignar primero el rol y habilitar después significa
que la cuenta nunca está habilitada sin permisos.

Las dos operaciones quedan anotadas en `auditoria`, con `actor_id` en `null`
—un operador en el editor SQL no tiene identidad de aplicación— y con
`detalles.ejecutado_por` indicando el rol de base de datos que las ejecutó.

---

## Paso 4 — Verificar

```sql
select * from administracion.estado_cuenta('nombre.apellido@uteq.edu.mx');
```

Esperado ahora:

| Columna | Valor |
|---|---|
| `habilitado` | `true` |
| `correo_confirmado` | una fecha (si está en `null`, falta confirmar el correo) |
| `roles` | `{admin}` |
| `permisos` | los 12 del catálogo ([matriz_permisos.md](matriz_permisos.md), §1) |
| `factores_mfa` | `0` por ahora |

Si `permisos` sale vacío o incompleto con el rol asignado, mira primero qué hay:
`select clave from public.permisos order by clave;`. Solo en una base **local o un
proyecto nuevo** se vuelve a ejecutar `20261203190700_datos_iniciales.sql`.
**Nunca sobre el proyecto en uso**: esa migración devuelve a `admin` cualquier
permiso que se hubiera revocado a mano (por ejemplo antes de una demostración).

---

## Paso 5 — Comprobar que el correo llega

Los pasos 2 a 4 comprueban el **esquema**: que ese UUID queda autorizado. No
comprueban que la persona pueda entrar.

La comprobación que sí se puede hacer ahora, y sin teclear ninguna contraseña
en una terminal que guarda historial:

**Authentication → Users →** la fila de la persona **→ Send password recovery**

Si el correo llega, están probadas tres cosas a la vez: la dirección es real,
Supabase envía correo, y la recuperación de contraseña funciona. Eso es lo que
responde a «qué pasa si alguien olvida la contraseña».

Si no llega, mira primero la carpeta de spam: el SMTP compartido de Supabase
acaba ahí a menudo (ver [configurar_auth.md](configurar_auth.md) §3).

**Lo que queda sin probar hasta la integración con Flutter:** que el correo y
la contraseña funcionen en un inicio de sesión real contra Supabase Auth. Es un
pendiente, no un hecho.

---

## Las demás cuentas

Lo mismo, cuenta por cuenta. Con siete personas no hace falta automatizarlo.

```sql
select administracion.asignar_rol('otra.persona@uteq.edu.mx', 'admin');
select administracion.habilitar_cuenta('otra.persona@uteq.edu.mx', true);
select * from administracion.estado_cuenta('otra.persona@uteq.edu.mx');
```

---

## Lo que ninguna de estas funciones puede hacer

Un administrador puede dar el rol de administrador a otra persona, y esa otra
puede devolvérselo. **La restricción de la base impide que alguien se asigne un
rol a sí mismo, pero no que dos personas se lo asignen mutuamente.** Eso no lo
impide ninguna base de datos. Lo que queda es el rastro en `auditoria`, que es
exactamente para lo que sirve.

Con siete cuentas de confianza es aceptable. Si algún día son cuarenta, hace
falta otra cosa: que asignar el rol de administrador exija dos personas.
