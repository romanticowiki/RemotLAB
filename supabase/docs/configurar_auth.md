# Configurar Supabase Auth — ajustes del panel

Esto es lo que **no** se puede poner en el SQL ni en `config.toml`: vive en el
panel del proyecto. Sin estos ajustes el esquema está bien pero la puerta de
entrada queda abierta.

> Los nombres de los menús del panel cambian cada pocos meses. Donde pongo una
> ruta y no la encuentres igual, busca el ajuste por su nombre: el ajuste existe
> aunque el menú se haya movido.

---

## 1. Crear el proyecto

1. [supabase.com/dashboard](https://supabase.com/dashboard) → **New project**.
2. Nombre: `aula-remota`.
3. **Contraseña de la base de datos**: generada, larga, y **guárdala en tu
   gestor de contraseñas**. Se necesita para `supabase db push`. Si se pierde
   se puede regenerar, pero es un paso extra.
4. Región: no hay región en México. Cualquiera de las de Estados Unidos sirve;
   para autenticar hablamos de decenas de milisegundos.
5. Plan gratuito.

**Un aviso del plan gratuito:** los proyectos sin peticiones durante unos días
se pausan, y un proyecto pausado no autentica a nadie. Si la app se usa de
lunes a viernes no debería pasar, pero conviene saberlo antes de depender de
esto para la presentación.

---

## 2. Cerrar el registro público — el ajuste más importante

**Authentication → Sign In / Providers → Email**

- **Allow new users to sign up**: **apagado**.

Si esto queda encendido, cualquiera con la URL del proyecto se crea una
identidad. No obtendría permisos (el trigger crea el perfil deshabilitado y sin
rol), pero no hay ninguna razón para dejarlo abierto.

Las cuentas de administrador se crean a mano: ver
[primer_administrador.md](primer_administrador.md).

---

## 3. Correo

**Authentication → Sign In / Providers → Email**

- **Confirm email**: encendido. Obliga a confirmar el correo antes de usar la
  cuenta; de paso prueba que el correo institucional es real.
- **Secure email change**: encendido (pide confirmación en las dos direcciones).

**Authentication → Emails** — plantillas de confirmación y de recuperación de
contraseña. Las de serie funcionan; si las traduces, revisa que el enlace
`{{ .ConfirmationURL }}` siga ahí.

**Limitación del servidor de correo de serie:** Supabase envía por su SMTP
compartido con un límite bajo de mensajes por hora, y los correos acaban en
spam con frecuencia. Para siete cuentas da igual. Si algún día hace falta,
**Project Settings → Auth → SMTP Settings** acepta un SMTP propio.

La recuperación de contraseña funciona sola por correo: no hay que programar
nada. Es la respuesta a «qué pasa si el administrador olvida la contraseña», y
el motivo de usar correos institucionales reales en vez de inventados.

---

## 4. Política de contraseñas

**Authentication → Sign In / Providers → Email** (sección de contraseñas), o
**Project Settings → Auth**

- **Minimum password length**: **12**. El valor de serie (6) es ridículo para
  una cuenta que apaga servidores.
- **Password requirements**: al menos letras y dígitos. No exijas símbolos
  raros: empuja a la gente a `Password1!` y a apuntarlo en un papel.
- **Leaked password protection** (HaveIBeenPwned): **encendido**. Rechaza
  contraseñas que ya aparecieron en filtraciones. Es gratis y es de lo que más
  protege por lo poco que cuesta.

Ninguno de los tres se puede poner en `config.toml`: solo existen en el panel.

---

## 5. Sesiones y tokens

**Project Settings → Auth**, sección de sesiones y JWT:

| Ajuste | Valor | Por qué |
|---|---|---|
| **JWT expiry** | `3600` (1 h) | Vida del token de acceso. |
| **Refresh token rotation** | encendido | Cada renovación invalida el token anterior. Si alguien roba uno usado, no sirve. |
| **Reuse interval** | `10` s | Margen para reintentos de red sin cerrar la sesión por un timeout. |
| **Time-box user sessions** | opcional | Máximo absoluto de una sesión, renovaciones incluidas. Razonable: 7 días. |
| **Inactivity timeout** | opcional | Cierra la sesión tras X sin usarla. |

Lo que estos valores **no** hacen: deshabilitar una cuenta no espera a que el
token caduque. El corte es inmediato porque las funciones de autorización
consultan `perfiles.habilitado` en cada petición. `jwt_expiry` solo limita
cuánto vive el token en sí. Ver [revocacion.md](revocacion.md).

---

## 6. MFA por TOTP

**Authentication → Multi-Factor Authentication** (o **Project Settings → Auth**)

TOTP viene activado de serie en todos los proyectos de Supabase, así que no hay
nada que encender: lo que hay que hacer es **inscribir cada cuenta de
administrador** con una app de autenticación (Aegis, 1Password, Google
Authenticator).

El panel permite controlar por separado el acceso a la API de inscripción y a
la de verificación. Déjalas como están salvo que quieras desactivar MFA.

**Esto se hace desde la app**, con `supabase.auth.mfa.enroll()`, así que queda
para la fase de integración con Flutter. No es un ajuste del panel y **no está
implementado todavía** — anotarlo como tal, no como hecho.

Para la presentación: que una cuenta que apaga una instancia de AWS esté
protegida por contraseña sola es una decisión defendible con siete personas de
confianza, pero merece aparecer en el apartado de trabajo futuro.

---

## 7. Firma de los JWT: pasar a claves asimétricas

**Project Settings → JWT Keys**

De serie los proyectos antiguos firman con un secreto simétrico (HS256): el
mismo valor firma y verifica, así que **cualquiera que pueda verificar un token
puede falsificarlo**. Si la API de la EC2 necesitara ese secreto para
comprobar los JWT, estaríamos guardando en el servidor una llave que también
firma.

Con claves asimétricas (ES256) hay una clave privada que solo tiene Supabase y
una pública que puede tener cualquiera. La API verifica con la pública y no
puede firmar nada.

Pasos, según la documentación de Supabase:

1. **Migrate JWT secret** — importa el secreto actual al nuevo sistema.
2. Se crea un **par de claves en espera** (standby). Elige **ECC (P-256 /
   ES256)**: las firmas son mucho más cortas que con RSA, lo que importa en un
   móvil con datos.
3. **Rotate keys** — pasa a firmar con el nuevo par. La documentación dice que
   no hay interrupción para la aplicación.
4. Cuando todo funcione, **revoca el secreto antiguo**.

El JWKS público queda en:

```
https://<ref>.supabase.co/auth/v1/.well-known/jwks.json
```

**Compruébalo abriéndolo en el navegador antes de confiar en la ruta**: la
documentación de Supabase da esa, y una de sus páginas de producto da
`/auth/v1/jwks`. Verifica cuál responde en tu proyecto.

Consecuencia práctica: **en la EC2 no hay que guardar ningún secreto de
Supabase.** Una cosa menos que rotar.

---

## 8. Claves de API

**Project Settings → API Keys**

Supabase está sustituyendo las claves antiguas:

| Antigua | Nueva | Dónde puede estar |
|---|---|---|
| `anon` (un JWT) | `sb_publishable_...` | En el APK, en el navegador, en un CLI. No es un secreto. |
| `service_role` (un JWT) | `sb_secret_...` | Solo en un servidor. **Se salta RLS entero.** |

- Crear las nuevas **no** desactiva las antiguas: siguen valiendo hasta que las
  desactives en ese mismo panel.
- Según la guía de migración, las antiguas se retiran **a principios de 2027**
  (otras páginas dicen finales de 2026; la fecha ha cambiado varias veces).
  Para un proyecto nuevo, empieza con las nuevas y no te preocupes del plazo.
- Las claves secretas nuevas **no son JWT**. Si algún día se envían a
  PostgREST, van en la cabecera `apikey`, no como `Authorization: Bearer`.

Para esta fase solo necesitas la **publicable** y solo cuando llegue la
integración con Flutter. La secreta no hace falta para nada todavía: no la
generes hasta que haya un servidor que la use.

---

## 9. Comprobación final

En **SQL Editor**, después de aplicar las migraciones:

```sql
-- RLS activada en las seis tablas
select relname, relrowsecurity
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and relname in ('perfiles','roles','permisos','usuarios_roles',
                  'roles_permisos','auditoria')
order by relname;
```

Las seis tienen que salir con `relrowsecurity = true`.

```sql
-- Nadie puede llegar a los catálogos desde la API
select table_name, grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and grantee in ('anon','authenticated')
order by table_name, grantee;
```

Solo deben aparecer dos filas: `SELECT` de `authenticated` sobre `perfiles` y
sobre `auditoria`. Cualquier otra cosa es un privilegio que sobró.

```sql
-- El catálogo quedó completo
select r.clave as rol, count(*) as permisos
from public.roles r
join public.roles_permisos rp on rp.rol_id = r.id
group by r.clave;
```

`admin` debe tener los **12** permisos del catálogo (la lista exacta está en
[matriz_permisos.md](matriz_permisos.md), §1). Mejor que contar, compara las
claves:

```sql
select clave from public.permisos order by clave;
```

Si faltan, mira primero cuáles. No reejecutes la migración de datos iniciales
sobre el proyecto en uso: devuelve a `admin` cualquier permiso que hayas
revocado a mano.

---

## 10. Lo que queda sin hacer en esta fase

- Inscribir MFA en cada cuenta (es trabajo de la app, §6).
- Integrar Flutter, la API y Lambda.
- Retirar el token estático de la API (ver [arquitectura.md](arquitectura.md) §4.1).
- **Probar que se puede encender la EC2 sin la app** (consola de AWS o CLI).
  Es la vía de emergencia si Supabase está caído, y ahora mismo es una
  suposición, no un procedimiento probado.
