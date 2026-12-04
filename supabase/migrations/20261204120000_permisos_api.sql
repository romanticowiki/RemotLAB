-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 08 - Permisos de la API y cierre del acceso anonimo a las funciones
-- =============================================================================
--
-- Hace dos cosas, y las dos son necesarias antes de que la API y la Lambda
-- empiecen a autorizar con JWT de Supabase:
--
--   1. Amplia el catalogo de 6 a 12 permisos: uno por cada endpoint de la API
--      que tiene entidad propia (ARQUITECTURA-SUPABASE.md, seccion 7).
--
--   2. Quita a anon el EXECUTE sobre las cinco funciones publicas. Ver el
--      comentario de la seccion 3: es un agujero real, comprobado en vivo.
--
-- Es idempotente: se puede reejecutar sin duplicar filas ni romper nada.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Los seis permisos nuevos.
--
-- Mismo tono que los seis de 20261203190700_datos_iniciales.sql. Cada uno
-- corresponde a UNA ruta de la API, para que se pueda hacer cumplir por
-- separado. Las lecturas siguen colgando de infraestructura.consultar porque
-- GET /api/v1/estado devuelve todo en una sola respuesta.
-- -----------------------------------------------------------------------------
insert into public.permisos (clave, nombre, descripcion)
values
  ('escritorios.observar',
   'Observar escritorios',
   'Ver en vivo el escritorio de una sesion abierta, sin tomar el control.'),

  ('sesiones.expulsar',
   'Expulsar sesiones',
   'Cerrar la sesion de un usuario del laboratorio. Es destructivo: pierde lo no guardado.'),

  ('sesiones.readmitir',
   'Readmitir sesiones',
   'Levantar la expulsion de un usuario para que pueda volver a entrar.'),

  ('sesiones.congelar',
   'Congelar sesiones',
   'Pausar los procesos de un usuario sin cerrar su sesion.'),

  ('sesiones.descongelar',
   'Descongelar sesiones',
   'Reanudar los procesos de un usuario que estaba congelado.'),

  ('avisos.reconocer',
   'Reconocer avisos',
   'Marcar un aviso del sistema como visto para que deje de insistir.')
on conflict (clave) do nothing;

-- -----------------------------------------------------------------------------
-- 2. El rol admin recibe los seis nuevos (y, por idempotencia, nada mas que
--    los que falten).
-- -----------------------------------------------------------------------------
insert into public.roles_permisos (rol_id, permiso_id)
select r.id, pe.id
from public.roles r
cross join public.permisos pe
where r.clave = 'admin'
  and pe.clave in (
    'escritorios.observar',
    'sesiones.expulsar',
    'sesiones.readmitir',
    'sesiones.congelar',
    'sesiones.descongelar',
    'avisos.reconocer'
  )
on conflict (rol_id, permiso_id) do nothing;

-- -----------------------------------------------------------------------------
-- 3. EL ARREGLO DEL AGUJERO: anon no puede ejecutar las funciones publicas.
--
-- Por que el revoke de 20261203190400_funciones_autorizacion.sql no bastaba:
-- aquel script hacia "revoke all on function ... from public". Eso quita el
-- EXECUTE que PostgreSQL concede a PUBLIC por omision. Pero Supabase, ademas,
-- configura ALTER DEFAULT PRIVILEGES en el esquema public para que toda
-- funcion nueva reciba EXECUTE concedido DIRECTAMENTE a anon, authenticated y
-- service_role. Ese grant a anon es una entrada propia en el ACL de la funcion,
-- distinta de la de PUBLIC, y "revoke ... from public" no la toca. Resultado,
-- comprobado en vivo: con la clave anonima, rpc/tiene_permiso devolvia HTTP 200.
--
-- Las funciones devuelven false o vacio sin sesion, asi que no filtraban datos,
-- pero no hay razon para dejarle a anon una puerta que no necesita.
--
-- Hay que revocar de anon de forma explicita.
-- -----------------------------------------------------------------------------
revoke all on function public.usuario_habilitado() from anon;
revoke all on function public.tiene_rol(text) from anon;
revoke all on function public.tiene_permiso(text) from anon;
revoke all on function public.mi_sesion() from anon;
revoke all on function public.registrar_evento(text, text, text, jsonb, text)
  from anon;

-- Que authenticated y service_role las conserven. Se repite el grant para que
-- esta migracion sea correcta aunque alguien la ejecute sola.
grant execute on function public.usuario_habilitado() to authenticated;
grant execute on function public.tiene_rol(text) to authenticated;
grant execute on function public.tiene_permiso(text) to authenticated;
grant execute on function public.mi_sesion() to authenticated;
grant execute on function public.registrar_evento(text, text, text, jsonb, text)
  to authenticated;

grant execute on function public.usuario_habilitado() to service_role;
grant execute on function public.tiene_rol(text) to service_role;
grant execute on function public.tiene_permiso(text) to service_role;
grant execute on function public.mi_sesion() to service_role;
grant execute on function public.registrar_evento(text, text, text, jsonb, text)
  to service_role;

-- Y para las funciones FUTURAS: que una funcion nueva en public no nazca
-- ejecutable por anon. Solo afecta a objetos creados por el rol que ejecuta
-- esta migracion (postgres); las que cree supabase_admin siguen su propia
-- regla y habria que revisarlas a mano.
alter default privileges in schema public revoke execute on functions from anon;
