# Revocar accesos

---

## 1. La distinción que hay que entender primero

Hay dos cosas que suenan igual y no lo son:

| | Revocar la **sesión** | Bloquear la **autorización** |
|---|---|---|
| Qué hace | Invalida los tokens que tiene la persona | Hace que la base diga «no» a cada operación |
| Dónde | Supabase Auth (panel o Admin API) | `perfiles.habilitado = false` |
| Cuándo surte efecto | Para el token de acceso actual, **hasta una hora después** | **En la siguiente petición** |
| Qué pasa si la persona ya tiene un JWT válido | Lo sigue teniendo hasta que caduque | No le sirve de nada |

**Un JWT emitido antes sigue siendo criptográficamente válido hasta que
caduca.** Supabase no puede «desfirmar» un token ya entregado. Por eso el corte
de acceso real no es cerrar la sesión: es que las funciones de autorización
consulten el estado actual de la cuenta en cada petición, que es exactamente lo
que hacen `usuario_habilitado()`, `tiene_rol()` y `tiene_permiso()`.

Dicho al revés: **si la autorización se decidiera leyendo los permisos que
vienen dentro del JWT, revocar no funcionaría durante una hora.** De ahí la
regla de [arquitectura.md](arquitectura.md) §3: la API y Lambda tienen que
volver a consultar el permiso, no fiarse del token.

---

## 2. Corte inmediato de una persona

Es lo primero que hay que hacer ante cualquier sospecha. Una línea:

```sql
select administracion.habilitar_cuenta('persona@uteq.edu.mx', false);
```

A partir de la siguiente petición: `usuario_habilitado()` devuelve `false`,
`tiene_rol()` devuelve `false`, `tiene_permiso()` devuelve `false` para todo, y
`mi_sesion()` devuelve la fila con `habilitado = false`, `roles = {}` y
`permisos = {}` (los roles vacíos desde la migración 09; antes salían llenos aunque
los permisos no).

La persona conserva el token, puede seguir abriendo la app, y no puede hacer
nada. Es lo que se busca: no hace falta coordinar nada con el teléfono.

Para rehabilitarla:

```sql
select administracion.habilitar_cuenta('persona@uteq.edu.mx', true);
```

---

## 3. Retirar un rol

Cuando la persona sigue siendo de confianza pero cambia de puesto:

```sql
select administracion.retirar_rol('persona@uteq.edu.mx', 'admin');
```

Si no tenía el rol, lo dice y no cambia nada. Queda anotado en `auditoria` con
`resultado = 'denegado'` y el número de filas afectadas, para que luego no haya
dudas de si se ejecutó.

---

## 4. Revocar un permiso a todo un rol

Cuando la decisión es «ningún administrador puede apagar el servidor»:

```sql
select administracion.revocar_permiso_de_rol('admin', 'infraestructura.apagar');
```

Efecto inmediato para **todas** las personas con ese rol.

Para devolverlo:

```sql
select administracion.conceder_permiso_a_rol('admin', 'infraestructura.apagar');
```

---

## 5. Frenos de emergencia

### Apagar un rol entero

```sql
select administracion.habilitar_rol('admin', false);
```

Nadie con ese rol puede hacer nada. Útil mientras se aclara un incidente, sin
tener que ir cuenta por cuenta.

### Apagar una operación para todo el mundo

```sql
select administracion.habilitar_permiso('infraestructura.apagar', false);
```

Esto es lo que se usaría **antes de la presentación del 4 de diciembre**: que
nadie pueda apagar la instancia por accidente durante la demostración, sin
tocar los roles de nadie.

Para volver:

```sql
select administracion.habilitar_permiso('infraestructura.apagar', true);
```

---

## 6. Cerrar las sesiones de Supabase

Esto **no** es el corte de acceso (para eso, el punto 2). Sirve para obligar a
volver a escribir la contraseña, por ejemplo si se sospecha que un teléfono se
perdió.

**Authentication → Users →** la fila de la persona **→ Sign out user**

O con la Admin API, desde un servidor con la clave secreta:

```
POST /auth/v1/admin/users/<user_id>/logout
```

**Por qué no hay una función SQL para esto.** Haría falta borrar filas de
`auth.sessions`, una tabla que administra Supabase. Escribir en las tablas
internas de Auth es exactamente lo que nos propusimos no hacer: si Supabase
cambia su esquema, la función se rompe sin avisar. El panel y la Admin API son
las vías con contrato.

Y además no haría falta: la cuenta deshabilitada ya no puede hacer nada,
sesión abierta o no.

---

## 7. Borrar una cuenta

**Authentication → Users →** la fila **→ Delete user**

Lo que ocurre en cascada:

| Tabla | Qué pasa | Por qué |
|---|---|---|
| `perfiles` | se borra la fila | `ON DELETE CASCADE` |
| `usuarios_roles` | se borran sus asignaciones | `ON DELETE CASCADE` desde `perfiles` |
| `usuarios_roles.asignado_por` | pasa a `null` donde esa persona asignó roles | `ON DELETE SET NULL` |
| `auditoria.actor_id` | pasa a `null` | `ON DELETE SET NULL` |
| `auditoria.actor_correo` | **se conserva** | es una copia, no una referencia |

Esa última fila es la razón de que `actor_correo` exista. Sin ella, borrar una
cuenta convertiría todos sus eventos en anónimos, y un registro que no se puede
atribuir no sirve de nada.

**Antes de borrar, piensa si deshabilitar no es suficiente.** Deshabilitar es
reversible y conserva el rastro completo. Borrar no se deshace.

---

## 8. Resumen: qué usar en cada caso

| Situación | Qué hacer |
|---|---|
| Sospecha de cuenta comprometida | `habilitar_cuenta(correo, false)` — primero esto, lo demás después |
| Teléfono perdido, la persona sigue siendo de confianza | Panel → Sign out user, y que cambie la contraseña |
| Cambia de puesto | `retirar_rol(correo, 'admin')` |
| Se va de la universidad | `habilitar_cuenta(correo, false)`, y borrar la cuenta cuando esté claro |
| Incidente general | `habilitar_rol('admin', false)` |
| Demostración en marcha | `habilitar_permiso('infraestructura.apagar', false)` |
| Contraseña olvidada | Panel → Send password recovery |

---

## 9. Lo que la revocación **no** depende de

No depende de que la EC2 esté encendida. No depende de ninguna sincronización
periódica. No depende de un `caduca_en` que haya que renovar.

Esto es deliberado. Un diseño en el que el permiso caduca si la EC2 no lo
confirma vuelve a meter el círculo que todo esto venía a romper: el viernes la
instancia se apaga sola, el lunes nadie puede encenderla porque su permiso
para encenderla caducó esperando a que la instancia lo confirmara.

La prueba C19 de `tests/seguridad_rbac.sql` comprueba que ninguna función de
este esquema sale a la red, precisamente para que esa dependencia no vuelva a
entrar sin que nadie se dé cuenta.
