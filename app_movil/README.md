# Aula Remota — aplicación móvil (AR-77)

Aplicación Flutter para supervisar y operar el laboratorio Aula Remota desde un
teléfono. Consume datos reales de la API de la instancia, abre escritorios con
una URL temporal de Guacamole y usa una AWS Lambda independiente para consultar
el estado de la EC2 y encenderla bajo demanda.

La aplicación no contiene datos de demostración ni credenciales del laboratorio.
La contraseña de la cuenta supervisora de Guacamole permanece en el servidor.

## Funciones

- Bienvenida de una sola aparición y acceso con usuario y contraseña.
- Laboratorio: estado general, recursos, servicios, sesiones y alertas.
- Sistema: recursos y detalle de los seis servicios.
- Escritorios: filtros, observación, congelación, reanudación y retiro según el
  estado de la sesión.
- Actividad: auditoría filtrada por tipo; el endpoint admite paginación.
- Avisos: alertas abiertas y resueltas, con acceso al servicio afectado.
- Cuenta: identidad y rol, tema claro/oscuro, servidor, avisos, PIN/biometría y
  cierre de sesión.
- Estados explícitos de carga, actualización, vacío, error, desconexión, sesión
  caducada, servidor apagado y servidor arrancando.

## Requisitos

- Flutter 3.35 o compatible con Dart 3.9.
- Android con acceso HTTPS a la API y, si se habilita el control de energía, a
  la Function URL de Lambda.
- API de Aula Remota con los endpoints descritos abajo.

Instala las dependencias y ejecuta la aplicación:

```powershell
cd "C:\Users\angel\Music\RFD Vistas\app_movil"
flutter pub get
flutter run --dart-define=AR_SERVIDOR=https://lab.aulasremotas.net
```

`AR_SERVIDOR` es opcional. Si no se define y aún no hay una dirección guardada,
la pantalla de acceso muestra el campo **Servidor**. La dirección también se
puede cambiar desde **Cuenta**.

Para compilar el APK de producción e instalarlo en un Android conectado:

```powershell
flutter build apk --release --dart-define=AR_SERVIDOR=https://lab.aulasremotas.net
adb install -r .\build\app\outputs\flutter-apk\app-release.apk
```

Por seguridad, el cliente exige HTTPS. `http://` solo se admite para
`localhost`, `127.0.0.1` o `::1` durante pruebas locales.

## Autenticación y roles

El acceso llama a `POST /api/v1/sesion` con JSON:

```json
{"usuario":"nombre","contrasena":"secreto"}
```

La respuesta incluye un token temporal, el usuario, el rol y su vigencia. Las
peticiones posteriores llevan `Authorization: Bearer <token>`. Un `401` invalida
la sesión local y devuelve al acceso; la interfaz no distingue si falló el
usuario o la contraseña.

Esta vía es **solo para maestro y alumno**. El rol `admin` ya no sale de
Guacamole: un administrador de Guacamole recibe `maestro` en la API, y la app
también lo degrada si un servidor anterior devolviera `admin`.

### Acceso del administrador (Supabase Auth)

El administrador se autentica contra Supabase, que no vive en la EC2, así que
puede entrar con la instancia apagada y encenderla desde el panel.

- El formulario sigue diciendo **Usuario**. Se teclea `2023371230` y se
  autentica `2023371230@uteq.edu.mx`: sin `@` se añade el dominio
  (`AR_DOMINIO_CORREO`, por omisión `uteq.edu.mx`); con `@` se usa tal cual.
- Un usuario que resuelve al dominio configurado se prueba primero contra
  Supabase. Si Supabase dice «credenciales» (o no está disponible en la
  instalación) se prueba el login de la API, que es el de maestro y alumno.
  Cualquier otra causa (cuenta deshabilitada, sin rol, Supabase caído, sin
  internet) se dice tal cual y no se reintenta por la otra puerta.
- Tras autenticar se llama al RPC `mi_sesion` y se comprueba, en este orden:
  perfil existe, `habilitado`, rol `admin` y permiso `app.acceder`. Si falla
  cualquiera se cierra la sesión de Supabase y la pantalla dice «Sin acceso»,
  no un error de red.
- Los permisos se guardan en Ajustes y mandan sobre la interfaz: **si falta un
  permiso, el botón no se pinta**. Quien manda de verdad es el servidor en cada
  petición.
- La sesión (con su token de renovación) la guarda el SDK en
  `flutter_secure_storage`, nunca en `SharedPreferences`. La contraseña no se
  guarda. La renovación del token la hace `supabase_flutter`; un 401 dispara
  una renovación y un reintento; si no se puede renovar, se pide acceso.
- La biometría y el PIN de `bloqueo.dart` son desbloqueo **local** y no
  sustituyen a la autenticación del servidor.
- API y Lambda reciben `Authorization: Bearer <access token de Supabase>`. La
  Lambda ya no usa `X-Auth-Token`.

Datos públicos por diseño (van en el cliente, se pueden cambiar al compilar):
`AR_SUPABASE_URL`, `AR_SUPABASE_KEY` (clave publicable) y `AR_DOMINIO_CORREO`.
Cualquier valor dentro del APK es recuperable. **Nunca** va aquí la clave de
servicio.

| Rol | Permisos |
|---|---|
| administrador (Supabase) | Los de `mi_sesion`, uno por uno: `infraestructura.*`, `auditoria.consultar`, `escritorios.observar`, `sesiones.*`, `avisos.reconocer`. El rol por sí solo no concede nada. |
| `maestro` (Guacamole) | Supervisa, consulta actividad y administra sesiones de clase. Nunca controla la EC2. |
| `alumno` (Guacamole) | Consulta el estado y solo puede abrir su escritorio asignado. |

Las operaciones no autorizadas reciben `403`; no se confía en lo guardado por
el teléfono para proteger el servidor.

### Mantener la sesión

- Activado: la sesión de Supabase (o el token de Guacamole) va al almacén
  seguro del sistema.
- Desactivado: vive solo en memoria y desaparece al cerrar la app.
- Cerrar sesión cierra la sesión de Supabase en este teléfono (alcance local,
  no cierra otros dispositivos) y borra identidad, token y permisos.

## Configuración del control de la EC2

Una cuenta con permiso puede guardar la Function URL en **Cuenta → Control del
servidor** (o compilarla con `AR_LAMBDA_URL`). **No hay token que pegar**: la
Lambda valida el JWT de Supabase de la sesión y consulta el permiso de cada
acción (`infraestructura.consultar`, `.encender`, `.apagar`, `.reiniciar`).
Cuando el laboratorio está apagado, **Inicio** permite encenderlo. La app envía
`estado` para consultar o `encender` para arrancar:

```http
POST <function-url>
Content-Type: application/json
Authorization: Bearer <access token de Supabase>

{"accion":"encender"}
```

`running` de AWS no es «listo»: hasta que la API responde, la app dice
«arrancando». Si la Lambda no contesta no se afirma que esté apagado.

Si Supabase cae, la app no puede encender la EC2; la vía de emergencia es la
consola de AWS (`aws ec2 start-instances`), fuera de la app.

## Contrato de la API

La base puede ser el origen (`https://lab.aulasremotas.net`) o terminar en
`/api`; el cliente normaliza ambas formas.

### Lectura

| Método y ruta | Uso |
|---|---|
| `GET /api/v1/salud` | Disponibilidad de la API sin token. |
| `GET /api/v1/estado` | Estado agregado del laboratorio. |
| `GET /api/v1/recursos` | CPU, memoria, disco, red y arranque. |
| `GET /api/v1/servicios` | Estado y detalle de los seis servicios. |
| `GET /api/v1/sesiones` | Capacidad y conexiones de escritorios. |
| `GET /api/v1/alertas` | Alertas abiertas y resueltas. |
| `GET /api/v1/avisos?estado=&limite=&desde=` | Historial de avisos filtrado y paginado. |
| `GET /api/v1/actividad?tipo=&limite=&desde=` | Eventos de auditoría paginados; requiere `admin` o `maestro`. |
| `GET /api/v1/escritorio?conexion=&quien=` | URL temporal de Guacamole; para un alumno solo su escritorio. |

`/api/v1/estado` expone `servicios[].direccion`. El campo histórico `puerto`
puede seguir presente por compatibilidad, pero no debe usarse como dirección.

### Acciones de sesión

Las acciones requieren una cuenta `admin` o `maestro`:

| Método y ruta | Efecto |
|---|---|
| `POST /api/v1/congelar?quien=&usuario=` | Detiene la sesión sin borrar el escritorio. |
| `POST /api/v1/descongelar?quien=&usuario=` | Reanuda una sesión congelada. |
| `POST /api/v1/expulsar?quien=&usuario=&motivo=` | Retira al usuario; conserva su escritorio. |
| `POST /api/v1/readmitir?quien=&usuario=` | Devuelve el acceso al usuario retirado. |

Después de una respuesta correcta, la app vuelve a pedir el estado completo; no
supone localmente que la operación tuvo éxito.

## Escritorio remoto

La app no implementa VNC. Solicita una URL temporal a la API y la abre en un
`WebView` de Guacamole. La API se autentica contra Guacamole dentro de la
instancia, por lo que la contraseña de Guacamole nunca llega al APK.

La vista comienza en modo observación. El control de teclado y puntero requiere
una acción explícita para evitar afectar por accidente el trabajo del alumno.

## Datos locales y secretos

| Dato | Almacenamiento |
|---|---|
| Token de sesión de Guacamole y sesión de Supabase (con su token de renovación) | `flutter_secure_storage` (almacén cifrado del sistema). Ningún token va a `SharedPreferences`. |
| Servidor, URL de Lambda, usuario, rol, origen de la sesión, permisos, tema, avisos, refresco y bienvenida | `SharedPreferences`; no son secretos. |
| PIN | Solo SHA-256 de `sal + PIN`, con sal aleatoria por dispositivo. |
| Biometría | La valida Android; la app recibe únicamente éxito o rechazo. |

Una instalación antigua que guardaba el token de sesión en
`SharedPreferences` se migra una sola vez al almacén seguro y elimina la copia
anterior. Si el almacén seguro no está disponible, la app no degrada el secreto
a preferencias sin cifrar.

No deben añadirse al proyecto tokens, contraseñas, archivos `.pem`, claves de
AWS ni `secrets.yml`.

## Estructura relevante

| Archivo | Responsabilidad |
|---|---|
| `lib/main.dart` | Arranque, tema y navegación raíz. |
| `lib/pantallas.dart` | Las ocho pantallas y sus estados de interfaz. |
| `lib/modelos.dart` | Modelos y parseo defensivo de las respuestas. |
| `lib/nucleo.dart` | Colores, cliente HTTP, sesión y preferencias. |
| `lib/bloqueo.dart` | PIN, biometría y bloqueo al volver del segundo plano. |
| `lib/escritorio.dart` | WebView de Guacamole en observación/control. |

## Verificación local

```powershell
cd "C:\Users\angel\Music\RFD Vistas\app_movil"
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

Las pruebas cubren parseo defensivo, derivados de ocupación, contrato HTTP,
sesión y almacenamiento seguro, contraste, PIN, estados de interfaz y capturas
golden. Para actualizar una golden de forma deliberada:

```powershell
flutter test --update-goldens test/pantalla_golden_test.dart
```

No se deben actualizar capturas solo para ocultar una regresión: primero se
revisa el cambio visual.

## Estado de despliegue

La API de producción se actualizó el 2 de diciembre de 2026. Para verificarla
con una cuenta real, ejecuta desde la raíz del proyecto:

```powershell
pwsh -File .\aulaRemota\probar-api.ps1 -Servidor https://lab.aulasremotas.net -Usuario admin -RolEsperado admin
```

Antes de cualquier `terraform apply`, el plan debe cumplir simultáneamente:

- `0 to destroy`.
- Ningún cambio en `aws_instance`.
- Ningún cambio en `aws_ebs_volume`.

Si aparece cualquiera de esos recursos, no se aplica el plan.
