Vigente a 4 de diciembre de 2026; aplica a la app móvil Aula Remota 1.0.0+1 (código del 4 de diciembre) y al portal de escritorios en lab.aulasremotas.net, con infraestructura en Cloudflare en modo DNS-only y EC2 t3.small.

# Aula Remota (AR-77): manual de usuario

Este manual cubre tres personas: el alumno, el maestro y el encargado del laboratorio. Cubre las filas "Documentación requerida" que tocan al usuario en `propuesta-cuatri/requerimientos-nuevos-10mo.md`: la guía de uso de observación, retiro y congelamiento desde la app (línea 49) con sus capturas y la evidencia de las restricciones por rol, y la guía para consultar y filtrar eventos (línea 86). El manual técnico es otro documento y no está en este fichero.

## 0. Cómo leer este manual

Cada afirmación lleva una de estas marcas en el texto cuando conviene saber hasta dónde llega el respaldo:

| Marca | Significa |
|---|---|
| Código | Lo comprobé abriendo el fichero que se cita. No significa que esté desplegado ni que se haya probado en el laboratorio real. |
| Prueba | Existe una prueba automática con ese nombre y la ejecuté hoy: pasa. Las pruebas de la app usan un cliente simulado (`MockClient`), no el servidor real. |
| Captura | Hay una imagen en el repositorio. Cada captura dice de qué versión y de qué origen es. |
| Sin ejercitar | No hay registro de haberlo hecho contra el laboratorio en producción. |

Dos avisos sobre las capturas, que conviene leer antes de usarlas como evidencia:

1. Muchas capturas de la app son de la vista previa interna (el selector de estados se ve abajo en la imagen) con datos de muestra, no del sistema real. Por ejemplo los 871 MB de memoria y los escritorios `alumno1` y `alumno2` que aparecen en las capturas del panel son datos de demostración; `poster/PENDIENTES_EVIDENCIAS.md:4` ya lo reconoce para los 871 MB. Sirven como evidencia de cómo se ve la interfaz, no de lo que midió el servidor.
2. Parte de las capturas son de versiones anteriores de la app y ya no coinciden con el código. Se listan en el apartado 9. La regla de este manual: lo que dice el texto sale del código de hoy; la captura ilustra, y si difiere, se dice.

## 1. Los tres roles y en qué se diferencian

| | Alumno | Maestro | Encargado |
|---|---|---|---|
| Por dónde entra | Navegador, portal de Guacamole en `lab.aulasremotas.net` | Portal y la app móvil, con la misma cuenta del portal | La app móvil, con una cuenta de administrador (Supabase) |
| Qué ve | Su escritorio | Estado del laboratorio, escritorios, actividad y avisos | Lo mismo que el maestro, más el encendido del servidor |
| Observar escritorios ajenos | No | Sí | Sí |
| Congelar y reanudar | No | Sí | Sí |
| Retirar y readmitir | No | Sí | Sí |
| Encender el laboratorio | No | No | Sí |
| Puede estar apagado el servidor y aun así entrar | No | No | Sí: su acceso no depende de la instancia |

Cómo está escrito en el código (Código):

- El maestro entra por el login de Guacamole y la API le da una lista cerrada de permisos: consultar, observar, congelar, reanudar, retirar, readmitir, reconocer avisos y consultar la actividad (`aulaRemota/ansible/roles/api/files/api.py`, `PERMISOS_SESION`, y `app_movil/lib/nucleo.dart`, `_permisosDocente`). Nada de infraestructura: la API le niega el encendido y la app no se lo pinta.
- El alumno, en la API, solo consulta y observa. En la app, si un alumno entra, solo ve el botón Observar sobre su propio escritorio activo (`app_movil/lib/pantallas.dart`, `_acciones`, rama `soloSuEscritorio`). La vía normal del alumno es el portal, no la app.
- El encargado en la app se llama "Administrador del laboratorio". Sus permisos vienen de la base de cuentas (Supabase) uno por uno; la tabla está en `supabase/docs/matriz_permisos.md`. Ese rol tiene, además, los permisos de apagar y reiniciar el servidor, pero la app de hoy no tiene botón de apagar ni de reiniciar: solo hay botón de encender.
- Un botón cuyo permiso falta no aparece. Quien decide en realidad es el servidor, que responde 403 a lo no autorizado.

Evidencia de las restricciones por rol, tal como existe hoy:

- Prueba: `PermisosDeSesionTest` y `RevalidacionDeSesionTest` en `aulaRemota/ansible/tests/test_api_supabase.py`. Cubren que un permiso fuera de la lista del rol da 403, que una ruta nueva no se abre sola al maestro, que las cinco acciones (observar, retirar, readmitir, congelar, reanudar) dan 200 a un maestro habilitado y que una cuenta deshabilitada después de emitir su token recibe 403 en el siguiente POST. Ejecuté ambas clases hoy: 11 pruebas, todas pasan. Corren contra la API en memoria con Guacamole y la base simulados.
- Prueba: en la app, `app_movil/test/estados_supabase_test.dart` comprueba que sin `sesiones.congelar` ni `escritorios.observar` solo queda el botón Retirar, y `app_movil/test/readmitir_test.dart` que sin `sesiones.readmitir` no hay botón Readmitir.
- Sin ejercitar: no hay registro de haber entrado al laboratorio real con una cuenta de alumno, una de maestro y una de administrador para comprobar lo que cada una ve y lo que se le niega. La lista final lo repite.

---

# Parte A. Alumno

## A.1 Requisitos

- Un navegador moderno en cualquier computadora o teléfono, con internet.
- Un usuario y una contraseña del portal. Los crea la persona que administra el laboratorio; el alumno no se los da de alta (`aulaRemota/ansible/README.md`, apartado "Añadir un alumno").
- Que el laboratorio esté encendido (ver A.4).

## A.2 Entrar al portal

1. Abre `https://lab.aulasremotas.net`. La raíz del sitio redirige al portal de Guacamole, en `/guacamole/` (Código: `aulaRemota/ansible/roles/caddy/templates/Caddyfile.j2`).
2. Escribe tu usuario y tu contraseña del portal.
3. Pulsa el botón para iniciar sesión.

Si olvidaste la contraseña, pídele a quien administra el laboratorio que la cambie. Este manual no documenta ninguna recuperación automática.

## A.3 Abrir tu escritorio

Tras entrar, el portal muestra el escritorio asignado a tu cuenta. Ábrelo desde ahí. Es un escritorio Linux con XFCE al que entras por el navegador, y es solo tuyo: tu cuenta no tiene permiso sobre los de los demás (Código: `aulaRemota/ansible/roles/docker_stack/templates/03-roles-permisos.sql.j2`; sin comprobar con una cuenta real, ver el apartado 1).

Tu trabajo queda en el escritorio mientras el servidor siga encendido. Cuando el servidor se apaga a las 22:30 o tras 40 minutos sin uso, los escritorios "conservan su trabajo en el disco", que es lo que dice la propia app; la configuración está en `aulaRemota/ansible/roles/apagado/defaults/main.yml` (Código). No hay prueba de restauración de ese trabajo tras un apagado real en los documentos de este repositorio.

Aviso: el apagado automático está configurado para las 22:30 o para 40 minutos sin uso, pero ahora mismo está desactivado a propósito por una marca que puso el encargado. Mientras esa marca no se quite, el servidor no se apaga solo. Además, nunca se ha visto un apagado real.

Si un maestro abre tu escritorio para mirarlo, el servidor de pantalla está configurado para compartirlo (`-AlwaysShared`), de modo que tu sesión no se cierra por eso (Código: `app_movil/lib/escritorio.dart`, comentario de cabecera).

## A.4 Si el escritorio no arranca

Mira primero qué ocurre y luego la causa probable:

| Lo que ves | Causa probable | Qué hacer |
|---|---|---|
| La página `lab.aulasremotas.net` no carga | El servidor está apagado (apagado de las 22:30 o por inactividad) o tu conexión falla | Comprueba tu internet. Si otras páginas cargan, avisa al encargado para que encienda el laboratorio. La app le dice que tarda entre uno y dos minutos en volver; esa cifra es el texto de la app, no una medición |
| El portal carga pero no te deja entrar | Usuario o contraseña incorrectos, o tu cuenta fue retirada por el maestro | Revisa mayúsculas y el usuario. Si estás seguro, pregunta a tu maestro si te retiró |
| Entras pero la pantalla del escritorio no responde a nada | El maestro congeló tu escritorio | Espera: un escritorio congelado queda detenido sin perder nada. El maestro lo reanuda |
| Se ve el portal pero el escritorio queda en negro o cargando | No lo he podido comprobar | Recarga la página. Si sigue igual, avisa al encargado |

No hay captura del mensaje exacto que ve un alumno retirado al intentar entrar al portal; no lo afirmo.

---

# Parte B. Maestro

El maestro puede todo lo del alumno y, además, supervisar la clase desde la app móvil. Para instalar la app, entrar y moverse por ella, lee los apartados 5.1 a 5.5. Para las acciones sobre los alumnos, el apartado 5.11 a 5.16.

## B.1 Qué puede hacer y qué no

Puede observar, congelar, reanudar, retirar y readmitir, y consultar la actividad y los avisos. No puede encender el laboratorio: si está apagado, la app le dirá que se lo pida al administrador.

## B.2 Advertencia que cambia cómo trabajas

Un escritorio congelado no responde a nadie, tampoco al maestro que lo observa. Está escrito así en el requerimiento (`propuesta-cuatri/requerimientos-nuevos-10mo.md:51`, "Un escritorio congelado no puede ser observado por nadie hasta que se descongele"), en la API (`api.py`, función `congelar`) y en la app: la fila de un escritorio congelado ofrece Reanudar y Retirar, y no ofrece Observar (Código: `pantallas.dart`, `_acciones`). Antes de congelar, termina de mirar lo que necesites.

## B.3 Flujos habituales

- Mirar a un alumno: Escritorios, tocar su fila, Observar (5.11).
- Una sesión con fallos o comportamiento anómalo: Congelar, revisar, Reanudar (5.12 y 5.13).
- Un examen con incidencia: Retirar, y al terminar Readmitir (5.14 y 5.15). Lee antes las consecuencias.

## B.3.1 Revisar el trabajo de un alumno retirado

Retirar deja el escritorio encendido con el trabajo dentro. Pero la app solo ofrece Observar sobre una fila con sesión activa (`_acciones`, rama `c.activa`), y tras un retiro completo el alumno ya no tiene sesión. En ese estado la fila muestra únicamente Readmitir. Es decir: desde la app no hay botón para mirar un escritorio sin sesión. El requerimiento prevé que el maestro lo revise por la conexión de solo lectura "(observar)", que existe en Guacamole (Código: `docker_stack/templates/02-conexiones.sql.j2`, `read-only=true`), y eso se hace desde el portal, no desde la app. No hay ninguna captura ni registro de haber revisado un escritorio retirado de esta manera; queda sin evidencia.

---

# Parte C. Encargado del laboratorio

Entra con la app, con una cuenta de administrador. No necesita que el servidor esté encendido para entrar: el acceso de administrador se autentica contra Supabase, que no vive en la instancia (`app_movil/README.md`, "Acceso del administrador").

Tareas propias:

1. Encender el laboratorio (5.8).
2. Ver quién está dentro (5.10 y la tarjeta Escritorios del Panel, 5.6).
3. Poner el PIN y la biometría (5.4).
4. Recibir el aviso de laboratorio listo (5.8 y 5.17).
5. Todo lo que hace el maestro: observar, congelar, reanudar, retirar y readmitir.

---

# 5. La aplicación móvil, apartado por apartado

## 5.1 Requisitos

- Un teléfono Android con internet. La versión mínima la fija Flutter, no la fijé yo; USE_BIOMETRIC pide Android 9 o superior para la biometría según el comentario del manifiesto (`app_movil/android/app/src/main/AndroidManifest.xml`).
- Una cuenta: de maestro (la misma del portal) o de administrador.
- Para el aviso de laboratorio listo, permitir notificaciones cuando Android lo pida la primera vez que pulses Encender.
- Para compilar la app: Flutter 3.35 o compatible con Dart 3.9 (`app_movil/README.md`). Esto no lo necesita quien solo usa la app.

## 5.2 Instalación

La app no está en ninguna tienda; se instala desde un APK (Código).

- El APK de producción se genera con `app_movil/compilar-produccion.ps1`, que incrusta la dirección `https://lab.aulasremotas.net` para que nadie la teclee. Con el parámetro `-Instalar` lo instala por adb en un teléfono conectado.
- El APK que existe hoy en `app_movil/build/app/outputs/flutter-apk/app-release.apk` está firmado con la clave de depuración de Android, no con una clave propia (informe de la ronda 1, APP-02, estado Parcial). Instalar una versión nueva encima conserva los datos mientras la firma no cambie. Cuando se firme de verdad, Android se negará a instalar encima: habrá que desinstalar, y eso borra el PIN, el servidor guardado y la sesión.
- Sin ejercitar: no hay registro en este manual de una instalación hecha con el APK de hoy en un teléfono. El APK compiló, nada más.

## 5.3 Inicio de sesión

1. La primera vez aparece una pantalla de bienvenida de una sola aparición: "Supervisión del laboratorio" y un botón Continuar.
2. En Acceso, escribe Usuario y Contraseña. Si la app no trae la dirección del servidor incrustada, aparece también el campo Servidor.
3. "Mantener la sesión abierta" viene marcada. Marcada, la sesión se guarda en el almacén seguro del teléfono; sin marcar, vive solo en memoria y desaparece al cerrar la app.
4. Pulsa Entrar.

Cómo decide la app a dónde ir (Código: `pantallas.dart`, `_autenticar`): un usuario que, con el dominio añadido, forma un correo de `uteq.edu.mx` se prueba primero como administrador contra Supabase; si Supabase dice que las credenciales no valen, se prueba el login de maestro y alumno contra la API. Un administrador de Guacamole recibe el rol de maestro en la API, no de administrador.

Mensajes que puedes ver:

- "Usuario o contraseña incorrectos." La app no distingue cuál de los dos falló.
- "No se pudo iniciar sesión", con la explicación de que, si eres administrador, revises la contraseña y, si eres maestro o alumno, el servidor puede estar apagado o tu conexión puede fallar. Es un caso real: cuando el laboratorio está apagado, un maestro no puede entrar porque su login pasa por la instancia.
- El enlace "¿No puedes entrar?" abre una hoja que remite a pedirle al administrador que cambie tu contraseña del portal.

La sesión del login de maestro y alumno dura 12 horas (`SESION_VIDA_SEG`; Código y Prueba `test_no_se_baja_la_vida_de_la_sesion`). La de administrador la gestiona Supabase y no verifiqué su duración. Si caduca, la app vuelve a Acceso con un aviso.

Intentos fallidos: la API responde 429 tras cinco fallos de la misma pareja de IP y usuario dentro de cinco minutos (`LOGIN_MAX_FALLOS`, `LOGIN_VENTANA_SEG`; Código, y Prueba en `LimiteDeIntentosTest`). Este cambio está desplegado en el servidor de producción desde el 4 de diciembre de 2026 y se comprobó contra él: se intentó engañar al servidor mandándole una petición con una cabecera que decía que venía de otro sitio (otra dirección IP), y no se dejó engañar; la auditoría del servidor anotó la dirección real de quien la mandó, no la inventada. Esa prueba usó un usuario que no existe, así que no acercó ninguna cuenta real al bloqueo. Lo que no se ha hecho en producción es provocar los cinco fallos seguidos hasta ver el 429; ese comportamiento está probado solo en local, en `LimiteDeIntentosTest`.

Captura: [`app_movil/capturas_telefono/2026-12-03-produccion/04_respuesta.png`](app_movil/capturas_telefono/2026-12-03-produccion/04_respuesta.png) muestra el rechazo "Usuario o contraseña incorrectos." en un teléfono. No existe ninguna captura de un inicio de sesión correcto contra producción; esa fila queda sin evidencia (NUEVO-04).

## 5.4 Biometría y PIN

Es un bloqueo local de la app. No sustituye al inicio de sesión, que sigue haciéndolo el servidor.

Cómo se activa: Cuenta, fila "Bloqueo por PIN y biometría". Sin bloqueo, la fila abre la creación del PIN: seis dígitos, se escriben dos veces, y la app rechaza PINs muy fáciles de adivinar ("Ese PIN es muy fácil de adivinar. Prueba otro."). El PIN se define antes de ofrecer la biometría porque es el respaldo si el sensor falla (Código: `app_movil/lib/bloqueo.dart`).

Cómo funciona:

- La app pide el PIN o la biometría al abrirse y al volver de segundo plano tras más de 30 segundos fuera (`graciaBloqueo`). Al bloquear, cierra las pantallas abiertas, incluido un escritorio remoto.
- La biometría la valida Android. La app solo recibe un sí o un no; nunca ve la huella ni el rostro. Si el sensor no reconoce, cae al teclado con el mensaje "No se reconoció. Intenta otra vez o usa tu PIN."
- Si no hay huella ni rostro registrado en el teléfono, o el teléfono no tiene sensor, la app lo dice y se entra con el PIN.
- Tres PINs incorrectos dejan una espera de 15 segundos; cada fallo siguiente la duplica (30, 60, 120, 240) hasta un tope de 300 segundos. El contador y la hora de espera se guardan en el teléfono, así que cerrar y volver a abrir la app no los reinicia (Prueba: `bloqueo_test.dart`, "el limite sobrevive a cerrar y reabrir la app (APP-04)").
- Con bloqueo activo, Cuenta lleva a una pantalla de seguridad con el interruptor de biometría, "Cambiar PIN" y "Desactivar el bloqueo". Activar o apagar la biometría y cambiar el PIN piden primero el PIN actual. Desactivar el bloqueo pide confirmación pero no el PIN actual.

Pruebas: ejecuté hoy `bloqueo_test.dart` y `ajustes_seguridad_test.dart` y pasan. El sensor biométrico se simula con ganchos de prueba. Sin ejercitar: no hay registro de haber probado el sensor real ni TalkBack real con la versión de hoy.

Capturas: [`evidencia-12-bloqueo-pin.png`](evidencia-12-bloqueo-pin.png) y [`evidencia-13-pin-incorrecto.png`](evidencia-13-pin-incorrecto.png), del 14 de agosto de 2026 en un teléfono, de una versión anterior: el diseño y el título cambiaron (hoy es "Confirma que eres tú", con acento) pero el teclado de seis dígitos, el mensaje de intentos restantes y la lógica son los mismos. En la de agosto el mensaje es "PIN incorrecto. Te quedan 2 intentos."

## 5.5 Navegación

Una barra inferior con cinco secciones: Inicio, Sistema, Escritorios, Actividad y Avisos. La de Avisos muestra un número cuando hay avisos abiertos. Arriba a la derecha está el icono de Cuenta. Con el texto del teléfono al 130 %, la etiqueta de la pestaña activa y el último filtro de Escritorios se recortan (hallazgo NUEVO-01). Hay una corrección en el código y 11 pruebas de widget que pasan (`app_movil/test/nav_filtros_escala_test.dart`, ejecutadas el 4 de diciembre), pero no hay captura posterior en el teléfono: está corregido y probado en pruebas de widget, sin verificar en pantalla real.

Las pantallas se actualizan solas cada 10 segundos por defecto y también se pueden actualizar tirando de la lista hacia abajo. Si falla una lectura, la app conserva lo que tenía y avisa con una franja inferior: "El teléfono no tiene conexión", "El servidor no responde", "El servicio de cuentas no responde" o "Tu cuenta ya no tiene permiso para esto". Si pierde el permiso, vuelve a Acceso.

## 5.6 Panel principal (Inicio)

Es la primera pantalla. En orden (Código: `_VistaInicio`):

1. Tarjeta "Servidor del laboratorio" con el estado general (por ejemplo "Atención") y tres medidores: Procesador, Memoria y Escritorios.
2. El aviso más importante abierto y un botón "Ver los N avisos".
3. "Próximo apagado": la hora (22:30) y la inactividad tras la que se apaga solo (40 minutos).
4. Servicios: seis barras de colores y la frase del servicio que falla, o "Todos responden con normalidad."
5. Escritorios: el resumen ("2 en uso · 1 congelado · 1 libre") y la lista, con los mismos botones de acción que en la pestaña Escritorios.

Captura: [`app_movil/capturas_telefono/2026-12-03-texto130/03-laboratorio-claro130.png`](app_movil/capturas_telefono/2026-12-03-texto130/03-laboratorio-claro130.png), con el texto al 130 %. Es de la vista previa, con datos de muestra (NUEVO-03). Las capturas del 1 de diciembre de este panel muestran además botones Reiniciar y Apagar que el código de hoy ya no tiene.

## 5.7 Estado de la infraestructura (Sistema)

Pestaña Sistema. Muestra Recursos (procesador, memoria, disco y "Encendido hace…") y la lista de seis servicios con su estado: Servidor, Entrada web, Portal, Traductor, Base de datos y Escritorios. Cada uno se abre para ver su detalle. Un dato que el servidor no pudo leer se muestra como "Sin datos" o con un guion; la app no lo presenta como cero ni como que no existe.

Captura: [`app_movil/capturas_telefono/2026-12-01-final/claro-4.png`](app_movil/capturas_telefono/2026-12-01-final/claro-4.png), vista previa con datos de muestra.

## 5.8 Encendido del servidor (solo encargado)

Cuando el servidor está apagado, Inicio muestra "El servidor está apagado" y un botón Encender, solo si la cuenta tiene el permiso `infraestructura.encender` y la dirección del control (Function URL) está configurada. Las demás pestañas dicen que la información volverá cuando arranque. Al maestro le dice que se lo pida al administrador.

1. Pulsa Encender. La primera vez, Android pide permiso de notificaciones: acéptalo si quieres el aviso con el teléfono guardado.
2. La pantalla pasa a "Encendiendo el servidor" y consulta el estado cada 10 segundos. Dice que el laboratorio tarda entre uno y dos minutos; es el texto de la app, no una medición.
3. Si aceptaste el permiso, puedes guardar el teléfono: un servicio en primer plano lo vigila y muestra "Encendiendo el laboratorio…". Cuando la API responde, la notificación dice "El laboratorio ya está disponible" ("Ya puedes entrar a tus escritorios.").
4. Si pasan 10 minutos sin estar listo, avisa "El laboratorio está tardando más de lo normal" y te manda a la app para ver qué servicio falta. Si la sesión caduca mientras vigila, avisa "No pude seguir comprobando".
5. Sin el permiso de notificaciones no hay aviso con el teléfono guardado: deja la pantalla abierta, que se actualiza sola.

"Encendida" en AWS no es "lista": la app espera a que la API responda antes de decir que está disponible. Si el servicio de cuentas (Supabase) cae, la app no puede encender; la vía de emergencia es la consola de AWS, fuera de la app (`app_movil/README.md`).

El aviso se puede apagar en Cuenta, "Avisarme cuando": "El laboratorio esté disponible tras encenderlo". Ese interruptor solo existe para quien puede encender.

Capturas: [`app_movil/capturas_telefono/2026-12-01-aviso/03-encendiendo-con-aviso.png`](app_movil/capturas_telefono/2026-12-01-aviso/03-encendiendo-con-aviso.png) (pantalla "Encendiendo el servidor", teléfono, 2 de diciembre) y [`app_movil/capturas_telefono/2026-12-03-texto130/15-apagado-encendiendo-claro130.png`](app_movil/capturas_telefono/2026-12-03-texto130/15-apagado-encendiendo-claro130.png) (estado de apagado o encendido con el texto al 130 %; no la abrí). Las otras capturas de esa carpeta (`04-` y `05-`) muestran notificaciones con contenido personal del teléfono y no las cito.

Pruebas: `aviso_encendido_test.dart` y `apagado_test.dart`; ejecuté la primera hoy y pasa. Sin ejercitar: no hay registro de que el aviso de "laboratorio listo" haya llegado tras un encendido real completo en producción.

## 5.9 Métricas

Tres medidores en Inicio (procesador en porcentaje, memoria usada en MB, escritorios ocupados sobre el límite) y tres en Sistema (procesador, memoria, disco en GB usados sobre el total). Son lecturas puntuales del servidor, con una caché de 3 segundos en la API (Código: `ESTADO_CACHE_SEG`). Las cifras que se ven en las capturas de este manual son de muestra. No hay en este manual ninguna medición real; no cites los valores de las capturas como resultados.

## 5.10 Sesiones (Escritorios)

Pestaña Escritorios. Filtros: Todos, En uso, Congelados, Libres. Encima de la lista va un resumen que cuenta lo mismo que la lista: `2 en uso · 1 congelado · 3 libres`, y añade ` · 1 retirado` o ` · 2 sin datos` solo cuando los hay.

**Un escritorio retirado no cuenta como libre.** Cada escritorio tiene un único dueño, así que mientras su cuenta esté bloqueada no lo puede usar nadie: contarlo entre los libres sería anunciar un hueco que no existe. Tampoco sale con el filtro "Libres"; se ve en "Todos", con su etiqueta. Cada fila tiene las iniciales del escritorio, su nombre, su estado con un punto de color y, si está ocupado, quién lo usa y desde cuándo.

Estados que puede tener una fila (Código):

| Estado | Significa |
|---|---|
| Congelado | Los procesos del escritorio están detenidos |
| En uso | Hay una sesión abierta |
| Retirado | La cuenta del dueño está bloqueada |
| Libre | Sin sesión, sin congelar, sin retirar y con el estado leído |
| Escritorio caído | El escritorio no responde |
| Sin datos | El servidor no pudo leer su estado. No se sabe si está libre u ocupado, y la app no lo adivina |

**Un escritorio retirado puede estar además en uso o congelado, y la fila lo dice todo junto**, separado por ` · `: `Retirado`, `Retirado · en uso`, `Retirado · congelado` o `Retirado · en uso · congelado`. Se hizo así a propósito: si la fila solo dijera "Retirado", el maestro no vería que el alumno sigue dentro cuando el corte falló a medias, que es justo cuando hace falta saberlo. Con el texto del sistema muy grande esa etiqueta puede ocupar dos líneas; es preferible a recortarla.

Al tocar una fila se despliega: hora de entrada, puerto VNC, última sesión (si el servidor la manda) y los botones de acción que tu cuenta permita. Los botones por estado:

| Estado de la fila | Botones |
|---|---|
| En uso | Observar, Congelar, Retirar |
| Congelado | Reanudar, Retirar |
| Retirado (sin sesión) | Readmitir |
| Retirado con la sesión aún abierta (si el corte falló) | Observar, Congelar, Retirar, Readmitir |
| Retirado y congelado | Reanudar, Retirar, Readmitir |
| Libre | ninguno |
| Sin datos | ninguno |

Mientras una acción está en curso, todos los botones se deshabilitan y el pulsado dice "Un momento…". Al terminar, la app vuelve a pedir el estado completo en vez de suponer que salió bien.

Capturas: [`app_movil/capturas_telefono/2026-12-03-texto130/05-escritorios-claro130.png`](app_movil/capturas_telefono/2026-12-03-texto130/05-escritorios-claro130.png) y [`app_movil/capturas_telefono/2026-12-01-final/claro-5.png`](app_movil/capturas_telefono/2026-12-01-final/claro-5.png). Ambas son de la vista previa y no muestran el estado Retirado, que es del 4 de diciembre. La primera tiene la etiqueta "Libres" recortada por el texto al 130 % (NUEVO-01). Hay una incoherencia declarada, NUEVO-02: con el filtro "Libres" el resumen cuenta escritorios libres mientras el estado vacío puede decir "No hay escritorios configurados"; el código de hoy ya distingue los dos casos, pero no está verificado en pantalla.

---

## Las cuatro acciones sobre un alumno: aviso obligatorio

Observar, congelar, reanudar y retirar existen en el código de la app (`pantallas.dart`, `_accionEscritorio`) y tienen pruebas con cliente simulado. Lo que nunca se ha hecho es ejecutarlas contra el laboratorio en producción (hallazgo PLI-01): todo lo que sabemos de su comportamiento viene del código y de pruebas con un cliente simulado.

Por eso, para el lector de este manual:

- No están probadas en producción. Describo cómo se usan según el código; no afirmo que funcionen en el laboratorio real.
- No son inexistentes. Los botones, los diálogos de confirmación y las llamadas a la API están implementados.
- Cobertura de pruebas que ejecuté hoy (`estados_supabase_test.dart`, `integracion_flujo_test.dart`, `readmitir_test.dart`, `bloqueo_test.dart`, `ajustes_seguridad_test.dart`, `aviso_encendido_test.dart`: 100 pruebas, todas pasan): Congelar con confirmación y relectura del estado; Retirar con diálogo y resultado; Readmitir con confirmación y errores 409, 400 y 403; que los botones Observar, Congelar y Retirar aparecen o no según los permisos. No encontré ninguna prueba que pulse Reanudar ni que abra la pantalla del escritorio remoto: esas dos tienen respaldo solo en el código.
- Del lado de la API hay pruebas de las cinco acciones con Guacamole y systemd simulados (`PermisosDeSesionTest`, `test_las_cinco_acciones_siguen_funcionando_para_un_maestro_habilitado`).
- El par retirar y readmitir se añadió a `aulaRemota/probar-api.ps1`, el script que sí habla con un servidor real, pero ese script no se ha ejecutado (informe de la ronda 1, PLI-01, estado Parcial). Para cerrar el hallazgo falta correrlo con el laboratorio encendido y una sesión real de un alumno, y repetir las cuatro desde el teléfono con una cuenta de maestro.
- Antecedente parcial: las capturas [`evidencia-08-escritorio-observando.png`](evidencia-08-escritorio-observando.png) y [`evidencia-09-escritorio-controlando.png`](evidencia-09-escritorio-controlando.png), del 14 de agosto de 2026, muestran la pantalla de observación en un teléfono con un escritorio real, en una versión anterior de la app y del servidor. No equivalen a una prueba de la versión de hoy.

`REPORTE-DESPLIEGUE.md` apartado 5.3 marca estas acciones como "No implementado". Es un documento anterior y en ese punto ya no es cierto.

## 5.11 Observación

1. En Escritorios, toca la fila de un escritorio en uso.
2. Pulsa Observar. La app pide al servidor una dirección temporal del portal y la abre dentro de la app, en horizontal. No hay diálogo de confirmación porque no quita nada a nadie.
3. La barra superior dice "Observando a" y el usuario, o "Solo observando". Un cartel dice "Tus toques no llegan al escritorio": la vista se actualiza pero la app no deja pasar los toques.
4. Para actuar, pulsa Controlar y confirma "¿Tomar el control?". El diálogo avisa de que, si la persona está usando el escritorio, verá moverse su ratón. El botón pasa a "Solo mirar" para volver al modo de observación.
5. Al salir con la flecha, si tenías el control, pregunta "¿Salir del escritorio?" y recuerda que la sesión del alumno sigue abierta.

Dos precisiones que salen del código y que conviene saber:

- La protección de no tocar es de la app, no del servidor. Observar sobre la fila de un alumno abre su conexión normal, que en Guacamole tiene control real de teclado y ratón; la app solo bloquea tus toques hasta que pulsas Controlar (`escritorio.dart`, comentario de cabecera). Existe además en el servidor una conexión de solo lectura por cada escritorio de alumno, con sufijo "(observar)", pensada para el maestro (`api.py`, `accion_de_conexion`); la app no la elige por sí misma desde el botón Observar.
- En el registro de eventos, abrir el escritorio de otra persona por su conexión normal se anota como "controlar", incluso si en el teléfono solo miraste. Solo la conexión "(observar)" se anota como "observar". Esto sale de leer `accion_de_conexion` y el flujo de la app; no lo comprobé contra el servidor y lo dejo señalado al supervisor.

Un escritorio congelado no ofrece Observar (apartado B.2).

Captura: las dos de agosto citadas arriba. Ahí se ve el título del escritorio, "Observando a guacadmin", el botón Controlar arriba a la derecha y el cartel "Tus toques no llegan al escritorio". En la de control se ve "Tienes el control" y el botón "Solo mirar".

## 5.12 Congelamiento

Congelar detiene todos los procesos del escritorio del alumno, incluido GNS3, sin matarlos: al reanudar siguen donde estaban. Técnicamente es `systemctl freeze` sobre la unidad `vncserver-<usuario>.service`, y exige systemd 246 o superior (Ubuntu 22.04 trae 249) (Código: `api.py`, `congelar`).

1. En la fila del escritorio en uso, pulsa Congelar.
2. Lee el diálogo: "¿Congelar PC-Alumno-1?" "Se detiene todo lo que está haciendo, sin perder nada. Mientras esté congelado nadie puede verlo, ni tú. Se continúa con Reanudar."
3. Confirma con Congelar. La fila pasa a "Congelado" en ámbar.

Consecuencias que debes tener presentes:

- Mientras está congelado el alumno no puede trabajar y el maestro tampoco puede observarlo.
- Congelar no cierra la sesión de Guacamole ni bloquea la cuenta.
- La API rechaza congelar si la unidad del escritorio no está activa ("El escritorio no está activo").
- Queda un evento "congelar" con el usuario como objetivo.

Estado de la evidencia: Prueba de que Congelar confirma, llama a la API y vuelve a leer el estado (`integracion_flujo_test.dart`, "Acceso → Inicio → Escritorios → Congelar confirma y vuelve a leer estado"). Sin ejercitar contra producción.

## 5.13 Reanudación

En la fila de un escritorio congelado, pulsa Reanudar. No pide confirmación porque no quita nada a nadie. La API ejecuta `systemctl thaw` y el escritorio vuelve exactamente a donde estaba. El evento queda como "congelar" con el motivo "descongelar" (Código: `congelar(..., congelar_ahora=False)`).

Estado de la evidencia: solo Código y la prueba de la API; la app no tiene una prueba que pulse Reanudar. Sin ejercitar contra producción.

## 5.14 Retiro

Retirar no solo corta la conexión del alumno. Hace dos cosas, en este orden (Código: `api.py`, `expulsar`; es el orden que fija el requerimiento):

1. Bloquea la cuenta del alumno en Guacamole. A partir de ahí el portal no lo deja volver a entrar.
2. Cierra las sesiones que tuviera abiertas.

El orden importa: si primero se cortara la conexión, el alumno podría reconectarse en el intervalo.

Lo que no hace: no apaga ni toca su escritorio. El escritorio sigue encendido con su trabajo dentro, para que el maestro pueda revisarlo. No es un castigo permanente: se deshace con Readmitir.

1. En la fila del escritorio en uso, pulsa Retirar (texto en rojo).
2. Lee el diálogo: "¿Retirar a alumno1?" "Se corta su conexión y se bloquea su cuenta: no podrá volver a entrar hasta que lo readmitas. Su escritorio sigue encendido con su trabajo dentro. Puedes deshacerlo con Readmitir."
3. Confirma. La app avisa durante 6 segundos del resultado, con una de estas tres formas:
   - "alumno1 retirado. Su cuenta quedó bloqueada y se cerró su sesión."
   - "alumno1 retirado. Su cuenta quedó bloqueada y no tenía sesión abierta."
   - Si la cuenta se bloqueó pero la sesión no se pudo cerrar: el aviso del servidor y "alumno1 podría seguir conectado." En ese caso la fila sigue mostrando Retirar y Readmitir y puedes reintentar.

Qué consecuencias tiene, que es lo que más importa:

- El alumno pierde el acceso al portal hasta que lo readmitas. No se avisa al alumno.
- Su trabajo no se pierde: el escritorio sigue vivo.
- La app no pide un motivo; el registro admite un campo `motivo` opcional, pero la app no lo envía.
- Queda un evento "expulsar" (la app lo llama Retirar). El tipo de evento es "seguridad".
- La fila pasa a "Retirado" y solo ofrece Readmitir (ver B.3.1 sobre cómo revisar el trabajo).

Estado de la evidencia: Prueba de que el diálogo dice lo que bloquea y que se deshace, y de los tres resultados (`readmitir_test.dart`, grupo Retirar). Sin ejercitar contra producción: ni retirar a un alumno real ni comprobar que el portal le niega la entrada.

## 5.15 Readmisión

Readmitir desbloquea la cuenta. Solo existe donde hay algo que deshacer: la fila debe estar en "Retirado" y tu cuenta debe tener el permiso `sesiones.readmitir`.

1. En la fila "Retirado", pulsa Readmitir.
2. Lee el diálogo: "¿Readmitir a alumno1?" "Se desbloquea su cuenta y podrá volver a entrar a su escritorio. Su trabajo sigue donde lo dejó."
3. Confirma. La app dice "alumno1 readmitido. Ya puede volver a entrar." y vuelve a leer la lista; la fila deja de decir Retirado.

Errores posibles, con lo que dice la app:

- 409: "Ahora no se puede readmitir a alumno1", porque el laboratorio no lo permite en este momento; inténtalo en un rato.
- 400: "El nombre de alumno1 no es válido para el servidor"; actualiza la lista y repite.
- 403: el mensaje de permiso de siempre; la app revisa tus permisos y vuelve a Acceso si perdiste el acceso.

El evento queda como "salida" con el motivo "readmitido", también de tipo "seguridad". No hay evento propio llamado "readmitir".

Estado de la evidencia: Prueba (`readmitir_test.dart`, grupo Readmitir: la fila Retirado y su botón, que el POST no lleva cuerpo, que no se manda nada antes de confirmar, los tres errores). Sin ejercitar contra producción.

## 5.16 Avisos

Pestaña Avisos. Filtros: Abiertas, Resueltas, Todas. Cada aviso tiene un título, una explicación y un enlace al servicio afectado, que abre ese servicio en Sistema. Con permiso `avisos.reconocer` aparece el botón Reconocer para marcar un aviso como visto; si ya se había resuelto, la app dice "Ese aviso ya se había resuelto." En Abiertas no se repite el estado en cada tarjeta.

Qué no hay: los avisos de servicio que necesita atención y de acceso bloqueado como notificación en el teléfono todavía no existen. Cuenta lo dice: "llegarán más adelante". El único aviso con notificación es el de laboratorio listo (5.8).

Captura: [`app_movil/capturas_telefono/2026-12-01-final/claro-7.png`](app_movil/capturas_telefono/2026-12-01-final/claro-7.png), vista previa con avisos de muestra.

## 5.17 Actividad

Pestaña Actividad, para cuentas con el permiso `auditoria.consultar` (maestro y administrador). Otras cuentas ven "La actividad es solo para maestros y administradores". Es el mismo registro de eventos que se explica en el apartado 6. La guía para consultarlo y filtrarlo está ahí.

Captura: [`app_movil/capturas_telefono/2026-12-01-final/claro-6.png`](app_movil/capturas_telefono/2026-12-01-final/claro-6.png), vista previa con eventos de muestra. Los títulos que muestra se formatean distinto de como los pinta el código de hoy; úsala solo para ver los filtros.

## 5.18 Configuración (Cuenta)

Se abre con el icono de arriba a la derecha. Tarjetas, de arriba abajo (Código: `PantallaCuenta`):

1. Tu usuario, tu rol ("Administrador del laboratorio", "Maestro" o "Alumno") y lo que puedes hacer.
2. Control del servidor: la dirección de la Function URL que enciende el laboratorio, con Guardar control. Solo para administradores con permiso de consulta. No pide ningún token: la Lambda valida tu sesión.
3. Apariencia: Claro u Oscuro.
4. Servidor: la dirección del laboratorio y Guardar dirección. Se usa en la próxima conexión.
5. Avisarme cuando: el interruptor del aviso de laboratorio listo (solo para quien puede encender y tiene la Function URL guardada) y la nota sobre los avisos futuros.
6. Bloqueo por PIN y biometría: Activado o Desactivado, y lleva a la pantalla del apartado 5.4.
7. Cerrar sesión.

La app compilada para producción ya trae la dirección del servidor y la Function URL (`compilar-produccion.ps1`), así que normalmente no hay que tocar 2 y 4.

Captura: [`app_movil/capturas_telefono/2026-12-01-cierre/05-cuenta-claro-abajo.png`](app_movil/capturas_telefono/2026-12-01-cierre/05-cuenta-claro-abajo.png). Está desfasada: muestra dos interruptores de aviso ("Un servicio necesite atención", "Se bloquee un acceso") que hoy son solo texto. La de [`08-cuenta-claro130.png`](app_movil/capturas_telefono/2026-12-03-texto130/08-cuenta-claro130.png) muestra un campo "Token de control" que el código de hoy ya no tiene.

## 5.19 Cierre de sesión

Cuenta, botón Cerrar sesión, abajo del todo. No pide confirmación. Cancela la vigilancia del aviso de encendido, borra el token del almacén seguro y el usuario, rol y permisos guardados, y te lleva a Acceso con "Sesión cerrada." Con Supabase cierra la sesión solo en este teléfono, no en otros dispositivos. Según el código, no borra el PIN ni el servidor guardado (Código: `nucleo.dart`, `cerrarSesion` y `_olvidarSesionLocal`); no lo he comprobado en un teléfono.

---

# 6. Guía para consultar y filtrar eventos

Es la guía que pide el requerimiento "Registro de eventos en formato JSON" (línea 86).

## 6.1 Qué se registra y dónde

La API escribe una línea JSON por cada acción relevante en `/var/log/aula-remota/eventos.jsonl` en el servidor (Código: `api.py`, `registrar_evento`). La ruta y las 14 rotaciones de logrotate están en `aulaRemota/ansible/roles/api/defaults/main.yml`. El fichero se crea con permisos 0640 para que no lo lean los usuarios del laboratorio.

Campos de cada línea: `ts` (hora UTC), `quien`, `accion`, `objetivo`, `resultado` (`ok` o `rechazado`), y cuando aplica `motivo`, `uuid` y `correo` (estos dos solo para cuentas de administrador de Supabase). No lleva contraseñas ni tokens.

Acciones válidas (Código: `ACCIONES_EVENTO`): `acceso`, `salida`, `observar`, `controlar`, `expulsar`, `congelar`, `reconocer`.

Cómo se registra lo que hace este manual:

| Lo que haces | Evento |
|---|---|
| Iniciar sesión (también los intentos rechazados, con `motivo` igual a `credenciales` o `bloqueado`) y abrir tu propio escritorio | `acceso` |
| Observar por la conexión de solo lectura "(observar)" | `observar` |
| Abrir la conexión normal del escritorio de otra persona | `controlar` |
| Retirar | `expulsar`, con `motivo` si se indicó |
| Readmitir | `salida` con `motivo` igual a `readmitido` |
| Congelar | `congelar` |
| Reanudar | `congelar` con `motivo` igual a `descongelar` |
| Reconocer un aviso | `reconocer` |
| Una acción sin permiso (identidad de Supabase) | La misma acción con `resultado` igual a `rechazado` |

Cerrar sesión no genera un evento `salida` que yo haya encontrado: en `api.py` la acción `salida` solo se escribe al readmitir. El requerimiento (línea 86) pide un evento de cierre de sesión; es una diferencia entre lo pedido y el código, no verificada contra el servidor.

## 6.2 Consultarlos y filtrarlos desde la app

Actividad, con los filtros Todo, Sesiones, Sistema y Seguridad (Código: `api.py`, `_tipo_evento`):

- Seguridad: `expulsar` y las readmisiones (`salida` con `readmitido`).
- Sesiones: `acceso`, `salida`, `observar`, `controlar` y `congelar`.
- Sistema: el resto, por ejemplo `reconocer`.

Los eventos salen del más reciente al más antiguo, agrupados por día (Hoy, Ayer, o la fecha). El botón "Ver más" pide la página siguiente, de 50 en 50, con un cursor que no cambia aunque lleguen eventos nuevos. Si el servidor manda el total, el pie dice cuántos ves de cuántos; si no, dice que son los más recientes y no inventa un número. Cada evento cae en un solo filtro además de Todo. La app no tiene búsqueda por usuario ni por fecha.

## 6.3 Consultarlos y filtrarlos en el servidor

Para quien administra el laboratorio con acceso por SSH. El fichero es una línea JSON compacta, sin espacios, por lo que `grep` basta. Probé estas cuatro con un fichero de muestra que creé en local y borré; no se ejecutaron contra el servidor real:

```
sudo tail -f /var/log/aula-remota/eventos.jsonl
sudo grep '"accion":"expulsar"' /var/log/aula-remota/eventos.jsonl
sudo grep '"quien":"maestro1"' /var/log/aula-remota/eventos.jsonl
sudo grep '"ts":"2026-10-02' /var/log/aula-remota/eventos.jsonl
```

El requerimiento nombra `jq` como herramienta estándar para esto, y `aulaRemota/REPORTE-DESPLIEGUE.md` (alrededor de la línea 672) trae un ejemplo:

```
sudo jq -r 'select(.accion=="acceso") | "\(.ts) \(.quien) -> \(.objetivo)"' /var/log/aula-remota/eventos.jsonl
```

No ejecuté ese comando: no hay `jq` en el equipo en que se escribió este manual y no sé si está instalado en la instancia. Los ficheros rotados por logrotate se llaman distinto; revisa `aulaRemota/ansible/roles/api/tasks/main.yml` para la configuración exacta.

Sin evidencia: este manual no incluye un fichero `eventos.jsonl` real generado en pruebas. La línea de ejemplo del requerimiento (`"ts":"2026-10-02T09:14:03Z"`) es un formato, no una captura de producción.

---

# 7. Solución de problemas

| Síntoma | Causa más probable | Qué hacer |
|---|---|---|
| La app dice "El servidor está apagado" | El apagado de las 22:30 o por 40 minutos sin uso | El encargado pulsa Encender (5.8). Si eres maestro, pídeselo |
| La app dice "No se pudo iniciar sesión" y eres maestro | El servidor apagado: tu login pasa por la instancia | Pide al encargado que lo encienda y reintenta |
| "Usuario o contraseña incorrectos." | Credenciales mal, o cuenta retirada | Revisa el usuario. Pide al administrador que revise la cuenta |
| Respuesta 429 al entrar | Cinco fallos seguidos desde la misma IP con el mismo usuario | Espera cinco minutos. No está comprobado en producción (ver 5.3) |
| La app volvió sola a Acceso | La sesión (12 horas) caducó o tu cuenta perdió el permiso | Vuelve a entrar |
| Falta un botón (Observar, Congelar, Retirar, Readmitir, Encender) | Tu cuenta no tiene el permiso, o el estado de la fila no lo admite | Mira la tabla de 5.10. Un botón sin permiso no se pinta |
| Un escritorio congelado no se puede observar | Es el comportamiento esperado | Reanúdalo primero |
| Tras retirar solo veo Readmitir | Ya no hay sesión que observar | B.3.1 |
| "Ahora no se puede readmitir" (409) | El laboratorio no lo permite en ese momento | Espera y reintenta |
| Un retiro dice "podría seguir conectado" | La cuenta se bloqueó pero la sesión no se cerró | Repite Retirar |
| Una franja dice "El servidor no responde" | La API no contestó | Los datos mostrados son viejos; la hora de la última lectura se indica |
| Sin aviso de laboratorio listo | No diste permiso de notificaciones o apagaste el interruptor | Deja la pantalla abierta; activa el permiso en Android |
| Olvidé el PIN | El PIN solo vive en este teléfono | Tres fallos dejan espera. No hay recuperación documentada del PIN; cerrar sesión no lo borra según el código. Desinstalar la app lo borra junto con la sesión y el servidor guardado (informe de la ronda 1, APP-02) |
| Etiquetas recortadas | Texto del teléfono al 130 % | Corregido en el código y probado en pruebas de widget; sin verificar en pantalla real (NUEVO-01) |

---

# 8. Recomendaciones de seguridad

- Activa el bloqueo por PIN en la app. El que tiene la app abierta puede retirar alumnos y congelar escritorios.
- Elige un PIN que no sea una secuencia ni una repetición; la app lo rechaza si es muy fácil.
- Quien cambia el reloj del teléfono puede saltarse la espera tras los fallos de PIN: la espera usa el reloj del teléfono (límite conocido de la ronda 1). El contador vive en las preferencias de la app, no en el almacén seguro.
- No compartas tu cuenta de maestro. Las acciones quedan registradas a nombre de la cuenta (apartado 6).
- Cierra sesión en un teléfono compartido o perdido, y pide al administrador que deshabilite la cuenta si se perdió. Ojo con lo que eso garantiza hoy: el cambio por el que la API vuelve a comprobar la cuenta en cada acción y la rechaza con 403 si está deshabilitada está en el código y probado (`RevalidacionDeSesionTest`, que corre contra un servidor simulado), y desde el 4 de diciembre de 2026 está también en el servidor. Lo que se comprobó en producción es otra cosa: que el código nuevo está allí y que la API arrancó bien después del despliegue; ese caso concreto (una cuenta deshabilitada rechazada con 403) no se ha probado contra el servidor real.
- Un retiro bloquea la cuenta del alumno y no se le avisa. Úsalo con un motivo claro y readmite cuando corresponda.
- Cuando mires a un alumno, recuerda que un roce en Controlar mueve su ratón; solo toma el control si hace falta.
- El alumno: no compartas tu usuario y contraseña del portal.
- Las capturas de teléfonos reales pueden mostrar notificaciones personales. Revisa antes de entregarlas o publicarlas.

---

# 9. Capturas citadas y su alcance

| Captura | De qué es | Limitación |
|---|---|---|
| `app_movil/capturas_telefono/2026-12-03-produccion/04_respuesta.png` | Rechazo "Usuario o contraseña incorrectos." | Es el rechazo, no un acceso correcto (NUEVO-04) |
| `app_movil/capturas_telefono/2026-12-03-texto130/03-laboratorio-claro130.png` | Panel | Vista previa, datos de muestra, texto al 130 % |
| `app_movil/capturas_telefono/2026-12-03-texto130/05-escritorios-claro130.png` | Escritorios | Vista previa; etiqueta "Libres" recortada |
| `app_movil/capturas_telefono/2026-12-03-texto130/08-cuenta-claro130.png` | Cuenta | Muestra "Token de control", que el código de hoy no tiene |
| `app_movil/capturas_telefono/2026-12-03-texto130/15-apagado-encendiendo-claro130.png` | Servidor apagado o encendiéndose | No la abrí; se cita por nombre |
| `app_movil/capturas_telefono/2026-12-01-final/claro-4.png` | Sistema | Vista previa; datos de muestra |
| `app_movil/capturas_telefono/2026-12-01-final/claro-5.png` | Escritorios | Vista previa; sin estado Retirado |
| `app_movil/capturas_telefono/2026-12-01-final/claro-6.png` | Actividad | Vista previa; títulos distintos a los de hoy |
| `app_movil/capturas_telefono/2026-12-01-final/claro-7.png` | Avisos | Vista previa |
| `app_movil/capturas_telefono/2026-12-01-cierre/05-cuenta-claro-abajo.png` | Cuenta | Desfasada: dos interruptores que hoy no existen |
| `app_movil/capturas_telefono/2026-12-01-aviso/03-encendiendo-con-aviso.png` | "Encendiendo el servidor" | Teléfono; no registra contra qué servidor |
| `evidencia-08-escritorio-observando.png` y `evidencia-09-escritorio-controlando.png` | Observar y Controlar | 14 de agosto; versión anterior |
| `evidencia-12-bloqueo-pin.png` y `evidencia-13-pin-incorrecto.png` | Bloqueo por PIN | 14 de agosto; versión anterior |

Capturas que este manual necesitaría y no existen: el diálogo de Retirar, el diálogo de Readmitir, la fila "Retirado", el diálogo de Congelar, la fila "Congelado" con Reanudar, la pantalla de seguridad de la biometría de hoy y un inicio de sesión correcto contra producción. Se han de tomar con la versión de hoy instalada en un teléfono, no con la vista previa.

---

# 10. Lo que queda sin evidencia

1. Observar, congelar, reanudar y retirar (y readmitir) ejecutadas contra el laboratorio en producción (PLI-01). Solo hay código y pruebas con cliente simulado.
2. Un inicio de sesión correcto contra producción con captura (NUEVO-04).
3. Las restricciones por rol comprobadas con cuentas reales de alumno, maestro y administrador en el laboratorio.
4. Que el portal niegue la entrada a un alumno retirado y el mensaje exacto que ve.
5. Que la revisión del trabajo de un alumno retirado, por la conexión "(observar)" del portal, funcione en producción.
6. Que Observar desde la app se anote como "controlar" o como "observar" en el servidor real (apartado 5.11).
7. El aviso de laboratorio listo tras un encendido real completo, y la duración real del encendido.
8. El sensor biométrico real y TalkBack con la versión de hoy.
9. Que el bloqueo por intentos fallidos funcione en el servidor real. El límite está desplegado desde el 4 de diciembre, pero no se provocaron los cinco fallos seguidos contra el servidor, así que el bloqueo en sí no se ha visto funcionar en producción; solo se comprobó qué dirección anota el servidor cuando alguien manda una cabecera falsa.
10. La instalación del APK de hoy en un teléfono.
11. Un fichero `eventos.jsonl` real generado en pruebas y el comando `jq` ejecutado.
12. Que este manual haya sido revisado por un maestro y un alumno reales. Es un documento generado el 4 de diciembre, no un documento revisado ni validado por usuarios.
13. Medidas reales del servidor: las cifras de las capturas son de muestra.
