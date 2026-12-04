-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 09 - Funciones futuras cerradas a PUBLIC, mi_sesion() coherente y aviso de
--      la tabla de auditoria
-- =============================================================================
--
-- Hace tres cosas pequenas. Ninguna toca datos ni concede nada nuevo.
--
--   1. Que una funcion nueva creada por el rol que ejecuta esta migracion
--      (postgres) no nazca ejecutable por PUBLIC, y por tanto tampoco por anon.
--   2. Que mi_sesion() devuelva lo mismo que tiene_rol() para una cuenta
--      deshabilitada: ningun rol.
--   3. Dejar escrito en la propia tabla public.auditoria que hoy esta vacia a
--      proposito, para que nadie la consulte creyendo que esta llena.
--
-- Es idempotente. Y, a diferencia de la 07, reejecutarla no devuelve ningun
-- permiso revocado a mano: no toca roles, permisos ni cuentas.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Privilegios por defecto de las funciones futuras.
--
-- La 08 hizo "alter default privileges in schema public revoke execute on
-- functions from anon", que solo quita la concesion directa que Supabase da a
-- anon. PostgreSQL, ademas, concede EXECUTE a PUBLIC en cada funcion nueva, y
-- anon es miembro de PUBLIC: la funcion de manana seguia siendo llamable con la
-- clave publicable sin sesion.
--
-- Por que esta sentencia NO lleva "in schema public": segun la documentacion
-- de PostgreSQL, los privilegios por defecto de un esquema se SUMAN al valor
-- global, y no pueden quitar lo que el valor global concede. El EXECUTE a
-- PUBLIC es justo el valor global de serie, asi que "revoke ... from public"
-- con "in schema" no tendria ningun efecto. Hay que quitarlo en global.
--
-- Alcance, para no prometer de mas:
--   - Solo afecta a funciones que cree el rol que ejecuta esta migracion
--     (postgres), en cualquier esquema. Las que cree supabase_admin (por
--     ejemplo al activar una extension desde el panel) siguen su propia regla
--     y hay que revisarlas a mano.
--   - No cambia ninguna funcion que ya exista. Las cinco publicas y las once de
--     administracion ya estan cerradas por su cuenta.
--   - Esto cierra la puerta SOLO a anon (y a PUBLIC). NO cierra la de
--     authenticated ni la de service_role: Supabase les concede EXECUTE sobre
--     toda funcion nueva de postgres en public con sus propias entradas de
--     privilegios por defecto (pg_default_acl), y "revoke ... from public" no
--     las toca. Comprobado en la base local: una funcion nueva creada por
--     postgres en public nace con proacl
--       {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
--     es decir, SI la puede ejecutar cualquier persona con sesion
--     (authenticated) y la clave secreta (service_role). Quien cree una
--     funcion nueva debe, por tanto, hacer "revoke execute ... from
--     authenticated, service_role" si no quiere eso, y "grant" expreso si
--     quiere algo distinto. Solo para anon el grant expreso es obligatorio.
--   - Cerrar tambien authenticated y service_role queda como decision aparte
--     (ver docs/matriz_permisos.md, seccion 5): puede romper funciones futuras
--     que hoy dependen de ese grant por defecto.
-- -----------------------------------------------------------------------------
alter default privileges revoke execute on functions from public;

-- -----------------------------------------------------------------------------
-- 2. mi_sesion(): los roles tambien dependen de que la cuenta este habilitada.
--
-- La subconsulta de permisos ya exigia p.habilitado y la de roles no, asi que
-- una cuenta deshabilitada recibia roles = {admin} y permisos = {} mientras
-- tiene_rol('admin') le devolvia false. Hoy los tres consumidores (app, API y
-- Lambda) miran "habilitado" antes que "roles", asi que no era explotable,
-- pero la seguridad no debe depender del orden en que el cliente pregunta.
--
-- create or replace conserva los grants de la 04 y de la 08: no hay que
-- volver a conceder ni a revocar nada. La firma de salida no cambia.
-- La fila sigue saliendo (con habilitado = false): la app necesita distinguir
-- "cuenta deshabilitada" de "sin perfil".
-- -----------------------------------------------------------------------------
create or replace function public.mi_sesion()
returns table (
  usuario_id      uuid,
  correo          text,
  nombre_completo text,
  habilitado      boolean,
  roles           text[],
  permisos        text[]
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    p.id,
    nullif(auth.jwt() ->> 'email', ''),
    p.nombre_completo,
    p.habilitado,
    coalesce((
      select array_agg(distinct r.clave order by r.clave)
      from public.usuarios_roles ur
      join public.roles r on r.id = ur.rol_id
      where ur.usuario_id = p.id
        and r.habilitado
        and p.habilitado
    ), '{}'::text[]),
    coalesce((
      select array_agg(distinct pe.clave order by pe.clave)
      from public.usuarios_roles ur
      join public.roles r           on r.id = ur.rol_id
      join public.roles_permisos rp on rp.rol_id = r.id
      join public.permisos pe       on pe.id = rp.permiso_id
      where ur.usuario_id = p.id
        and r.habilitado
        and pe.habilitado
        and p.habilitado
    ), '{}'::text[])
  from public.perfiles p
  where p.id = auth.uid();
$$;

comment on function public.mi_sesion() is
  'Perfil, roles y permisos de quien llama, en una sola llamada. Una cuenta '
  'deshabilitada recibe su fila con habilitado = false y roles y permisos '
  'vacios, igual que tiene_rol() y tiene_permiso(). Devuelve cero filas si no '
  'hay sesion o no hay perfil: la app debe tratar ese caso como "sin acceso", '
  'no como un error de red.';

-- -----------------------------------------------------------------------------
-- 3. La tabla de auditoria esta vacia a proposito.
--
-- Ningun componente llama hoy a registrar_evento(): la API de la EC2 y la
-- Lambda siguen escribiendo el registro de lo que hace la gente en
-- /var/log/aula-remota/eventos.jsonl, dentro de la instancia. Esta tabla solo
-- recibe lo que un operador anota a mano con administracion.anotar(). Decision
-- y motivos en supabase/docs/auditoria.md.
-- -----------------------------------------------------------------------------
comment on table public.auditoria is
  'VACIA A PROPOSITO. El registro real de lo que se hace desde la app '
  '(encender, apagar, expulsar, congelar, abrir escritorios) NO esta aqui: '
  'vive en /var/log/aula-remota/eventos.jsonl dentro de la EC2 y se lee con '
  'GET /api/v1/actividad. Esta tabla solo recibe las anotaciones manuales de '
  'un operador (administracion.anotar) y queda preparada para cuando la API '
  'llame a registrar_evento(). Que no haya filas aqui NO significa que no '
  'haya pasado nada. Solo insercion: ni los clientes ni service_role pueden '
  'modificar ni borrar filas. Ver supabase/docs/auditoria.md.';
