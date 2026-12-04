# Arquitectura de autenticación — Supabase, fase 1

Aula Remota (AR-77) · RFD Innovations · diciembre de 2026

---

## 1. El problema que resuelve

Hoy la app móvil valida el acceso contra la API que corre **dentro** de la
instancia EC2. Eso crea un círculo:

```
La EC2 está apagada
   -> la API no responde
      -> el administrador no puede entrar en la app
         -> no puede encender la EC2
```

Es exactamente el momento en que más falta hace entrar. El viernes a las 22:30
la instancia se apaga sola; el lunes a las 07:00 nadie puede encenderla desde
el teléfono porque para encenderla necesita que la instancia confirme que tiene
permiso para encenderla.

La solución es que la **identidad** viva fuera de la EC2. Supabase Auth
autentica; la EC2 ya no participa en decidir quién eres.

---

## 2. Tres ámbitos de autorización, no uno

El error que hay que evitar es meter todo bajo la palabra «rol». Que alguien
sea maestro en Guacamole y que alguien pueda apagar una instancia de AWS no son
el mismo permiso: son permisos distintos, en sistemas distintos, con
consecuencias distintas.

| Ámbito | Quién lo guarda | Qué decide | Qué pasa si la EC2 está apagada |
|---|---|---|---|
| **Identidad de la app** | Supabase Auth (`auth.users`) | Quién eres | Sigue funcionando |
| **Permisos de infraestructura** | Supabase (estas tablas) | Si puedes encender, apagar, reiniciar, consultar | Sigue funcionando |
| **Permisos académicos** | Apache Guacamole (MariaDB en la EC2) | Qué escritorio ve un alumno o un maestro | No aplica: si está apagada, no hay escritorios |
| **Acciones vivas** | La API de la EC2 | Ejecutar la acción ya autorizada | No aplica |

Esta fase construye **solo la segunda fila**, y la primera la delega en
Supabase Auth. No migra usuarios de Guacamole, ni guarda contraseñas de
Guacamole, ni toca la base de datos del laboratorio.

Consecuencia que conviene tener clara: **no hay duplicación de verdades**. Un
maestro de Guacamole no aparece en Supabase. Las cuentas de Supabase son las
siete personas que administran el sistema, no los cuarenta y siete alumnos.

---

## 3. Flujo de autenticación

```
  App móvil (Flutter)
        |
        |  1. correo institucional + contraseña
        v
  Supabase Auth  ──────────────────────────────────┐
        |                                          │
        |  2. JWT firmado (ES256)                  │  Pase lo que pase
        |     + refresh token                      │  con la EC2, estos
        v                                          │  dos pasos funcionan
  PostgreSQL de Supabase                           │
        |                                          │
        |  3. mi_sesion()  ->  perfil, roles,      │
        |                      permisos efectivos  │
        v                                          │
  La app ya sabe qué botones mostrar ──────────────┘
        |
        |  4. acción real: "enciende el servidor"
        v
  Lambda (encender)  /  API en la EC2 (el resto)
        |
        |  5. verifica el JWT contra el JWKS público de Supabase
        |     y vuelve a consultar tiene_permiso() en cada petición
        v
  AWS EC2
```

El paso 5 es el que no se puede saltar: **la API y Lambda tienen que volver a
comprobar el permiso**, no fiarse de lo que diga el JWT. Un token emitido hace
diez minutos no sabe que al usuario se le acaba de retirar el permiso.

Detalle que ahorra trabajo: para comprobar un JWT firmado con clave asimétrica,
la API **no necesita ningún secreto de Supabase**. Le basta el JWKS público:

```
https://<ref>.supabase.co/auth/v1/.well-known/jwks.json
```

En la EC2 no hay que guardar ni rotar ninguna clave de Supabase.

---

## 4. Lo que ya existe y hay que retirar

Dos cosas que encontré en el código actual y que esta arquitectura tiene que
reemplazar, no convivir con ellas:

### 4.1 El token estático es una puerta lateral sin identidad

En `aulaRemota/api/` la función de identidad hace esto:

```python
if TOKEN and hmac.compare_digest(token, TOKEN):
    return {"usuario": None, "rol": "admin", "heredado": True}
```

Quien tenga ese token es **administrador completo y anónimo**. El `quien` de la
auditoría lo declara el propio cliente. No es un riesgo teórico: el 3 de
diciembre de 2026 yo mismo compilé con él un APK que entra directo al panel.

**Mientras ese token se siga aceptando, todo lo demás es decorativo.** Por eso
retirarlo es una fase del plan de integración, no limpieza posterior.

### 4.2 Las sesiones de la API viven en memoria

`_sesiones_api` es un diccionario del proceso. Cada reinicio del servicio
cierra la sesión de todo el mundo — y desplegar con Ansible reinicia el
servicio. Es una fragilidad independiente de que la EC2 esté apagada, y
desaparece cuando la sesión la lleva Supabase.

---

## 5. Decisiones de diseño y por qué

### 5.1 RBAC con tabla de permisos, no una columna por permiso

Una columna booleana por permiso obliga a migrar el esquema y volver a
desplegar la app cada vez que aparece un permiso nuevo. Con `permisos` +
`roles_permisos`, un permiso nuevo son dos `INSERT`.

### 5.2 Sin tabla de excepciones individuales — todavía

En el diseño general propuse `permisos_excepcion` (con `caduca_en`) para el
caso «este maestro sí puede apagar, y hasta el viernes». **Con un solo rol no
aporta nada y hay que mantenerla igual**, así que no está implementada. Queda
documentada como ampliación: cuando exista un segundo rol, se añade sin tocar
ninguna tabla existente.

Esto corrige mi propia recomendación anterior: era correcta para el escenario
multi-rol, y es peso muerto en el de hoy.

### 5.3 Los catálogos no se exponen por la API

`roles`, `permisos`, `usuarios_roles` y `roles_permisos` tienen RLS activada y
**cero políticas**, y además se les quitaron los privilegios de tabla a `anon`
y `authenticated`. La app nunca los lee: los lee `mi_sesion()`, que es
`SECURITY DEFINER`.

Resultado: un usuario no puede asignarse un rol ni concederse un permiso no
porque una política se lo niegue, sino porque **no existe ninguna vía**.

### 5.4 La caducidad no depende de la EC2

Ni un `caduca_en` que haga falta renovar, ni una sincronización periódica. El
corte de acceso es `perfiles.habilitado = false`, y surte efecto en la
siguiente petición. Si la caducidad dependiera de que la EC2 confirmase los
permisos, el círculo del punto 1 volvería por la puerta de atrás.

### 5.5 La auditoría sella la identidad

`actor_id` sale de `auth.uid()` dentro de `registrar_evento()`. No hay
parámetro para falsificarlo, y los clientes no tienen `INSERT` sobre la tabla.
Además se guarda una copia del correo del JWT: si se borra la cuenta, la fila
no pierde a quien la causó.

> **Hoy esta tabla no la escribe ningún componente.** El registro de lo que se
> hace desde la app sigue siendo el JSONL de la EC2, y la sellada de identidad que
> describe esta sección solo aplica a lo que llegue por `registrar_evento()`, que
> nadie llama todavía. Qué hay y qué falta: [auditoria.md](auditoria.md).

A `service_role` se le quitan `UPDATE`, `DELETE` y `TRUNCATE` sobre
`auditoria`. Se salta RLS, pero no los privilegios de tabla, así que «solo
inserción» es una garantía real y no una política que la clave secreta pueda
ignorar.

---

## 6. Cuatro estados de interfaz, no dos

Cuando la app consulte el estado del laboratorio tendrá que distinguir cuatro
situaciones, no dos:

1. **En vivo** — la API responde. El dato es de ahora.
2. **Espejo reciente** — la API no responde, pero hay un dato de hace poco.
3. **Espejo viejo** — el dato es de hace horas. Se muestra con su hora.
4. **No se sabe** — ni la API ni Lambda responden. **No se puede afirmar que
   esté apagado**: puede ser la conexión del teléfono.

El cuarto estado es el que se suele olvidar, y es el que convierte un fallo de
red en un «servidor apagado» falso.

---

## 7. Riesgos, sin maquillaje

**Esto convierte un sistema de autenticación en tres.** Supabase Auth para la
identidad, Guacamole para los escritorios, y la API para las acciones. Dos
verificadores de JWT distintos. Está justificado por el problema del punto 1,
pero **no es gratis de mantener**, y quien herede el proyecto debe saberlo.

**Mete una dependencia externa** en un proyecto que hoy corre entero en
infraestructura propia. Si Supabase está caído, nadie entra en la app. Eso solo
es aceptable si hay otra vía documentada **y probada** para encender la EC2: la
consola de AWS o el AWS CLI. Probada, no supuesta — conviene hacerlo una vez y
anotar los pasos antes de confiar en que funciona.

**El plan gratuito de Supabase pausa los proyectos inactivos** tras una
semana sin peticiones. Un proyecto pausado no autentica a nadie. Si la app se
usa de lunes a viernes no debería pasar, pero es un modo de fallo real que hay
que vigilar.

**El trigger sobre `auth.users`** se ejecuta dentro del alta de usuario: si
falla, el alta falla. Por eso solo hace un `INSERT ... ON CONFLICT DO NOTHING`
sobre una tabla propia y nada más.

**El `postgres` del editor SQL puede modificar la auditoría.** Contra el dueño
de la base no protege ningún privilegio. Si eso llegara a importar de verdad,
el registro tendría que vivir en otro sistema.

---

## 8. Lo que esta fase NO hace

- No toca la app Flutter.
- No toca la API de Aula Remota, ni Lambda, ni Terraform, ni Ansible.
- No sincroniza con Guacamole ni guarda sus contraseñas.
- No implementa Firebase ni notificaciones.
- No guarda métricas de CPU, RAM o disco, ni histórico de sesiones.
- No crea ninguna cuenta: eso es [primer_administrador.md](primer_administrador.md).

---

## 9. Documentos relacionados

- [modelo_datos.md](modelo_datos.md) — diagrama entidad-relación y diccionario de datos
- [matriz_permisos.md](matriz_permisos.md) — qué puede hacer cada rol y cada tabla
- [configurar_auth.md](configurar_auth.md) — ajustes del panel de Supabase
- [primer_administrador.md](primer_administrador.md) — alta de la primera cuenta
- [revocacion.md](revocacion.md) — cortar el acceso, y la diferencia entre sesión y autorización
- `../../DISENO-SUPABASE.md` — el diseño general del que esta fase es el primer trozo
