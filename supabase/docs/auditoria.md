# La tabla `public.auditoria` está vacía a propósito

**Si consultas esta tabla y no ves nada, no significa que nadie haya hecho
nada.** El registro de lo que la gente hace desde la app no está aquí.

## Dónde vive el registro de verdad

| Qué | Dónde | Cómo se lee |
|---|---|---|
| Encender, apagar, reiniciar, expulsar, readmitir, congelar, descongelar, abrir escritorios, reconocer avisos | `/var/log/aula-remota/eventos.jsonl`, **dentro de la EC2** (`EVENTOS_RUTA` en `aulaRemota/ansible/roles/api/files/api.py`) | `GET /api/v1/actividad`, con el permiso `auditoria.consultar` |
| Operaciones que un operador ejecuta a mano con `administracion.*` (alta de rol, habilitar cuenta, conceder permiso) | Esta tabla, vía `administracion.anotar()` | `select * from public.auditoria order by creado_en desc;` en el editor SQL |

Lo único que puede haber en `public.auditoria` hoy son esas anotaciones
manuales, con `actor_id` nulo (un operador en el editor SQL no tiene identidad de
aplicación). Si la base es nueva o nadie ha operado a mano, tiene cero filas.

## Por qué no tiene escritor (decisión de la fase 1)

Se decidió **no** darle escritor ahora y documentarlo, por tres motivos:

1. **Escribirla es código de otros componentes.** Haría falta que `api.py` y la
   Lambda llamen a `POST /rest/v1/rpc/registrar_evento` con el JWT de la
   persona. Eso no es SQL, y mezclarlo con el cierre de la base habría tocado
   ficheros que llevan otros.
2. **La función hoy no tiene topes.** `registrar_evento()` solo exige `app.acceder`
   y que `accion` no esté vacía: no limita el tamaño de `recurso` ni de
   `detalles`. Con un escritor en uso, cualquiera de las cuentas con acceso podría
   llenar una base del plan gratuito. Los topes (longitud de `accion` y
   `recurso`, tamaño de `detalles`) tienen que ir **antes** que el escritor.
3. **El argumento original se quedó corto.** La migración 03 dice que la tabla
   arregla que, en el JSONL, el campo «quién» lo declara el cliente. La API ya
   toma el uuid y el correo de la identidad autenticada, no de lo que manda el
   cliente, y rechaza acciones fuera de `ACCIONES_EVENTO`. Lo que la tabla sí
   aportaría es **durabilidad**: el JSONL muere con la instancia.

## El riesgo que esto deja abierto

El registro real está en el mismo disco que un `terraform apply` ya recreó una
vez (el 29 de noviembre). Si la EC2 se recrea, **se pierde el historial de quién
hizo qué**. La garantía de «solo inserción, ni `service_role` puede alterarla»
está implementada en la base, pero no protege nada que no se escriba en ella.

Mientras no haya escritor, quien necesite conservar evidencia para la entrega
debe **copiar el JSONL fuera de la EC2** antes de tocar la infraestructura (con
Session Manager, `cat /var/log/aula-remota/eventos.jsonl`, y guardarlo junto al
respaldo de [respaldo.md](respaldo.md)). Esta copia no se hace sola.

## Qué hace falta para ponerla en uso (fase siguiente)

1. Migración con los topes: `accion <= 64`, `recurso <= 200`,
   `pg_column_size(detalles) <= 4096`, y un caso nuevo en `tests/seguridad_rbac.sql`.
2. En `api.py` y en la Lambda, tras autorizar y junto a la línea del JSONL:
   `rpc/registrar_evento` con el **mismo JWT** de la persona, con `p_accion` ya
   validada contra `ACCIONES_EVENTO`, `p_recurso` como `<tipo>/<id>` y
   `p_solicitud_id` para cruzarlo con el JSONL, envuelto de forma que una
   auditoría caída nunca haga fallar la petición.
3. Cuando eso exista, borrar este documento y el aviso del `comment on table`.

El aviso también está **en la propia tabla**: `\d+ public.auditoria` o
`select obj_description('public.auditoria'::regclass);` lo muestran (migración
09).
