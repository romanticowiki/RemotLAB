-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 04 - Funciones de autorizacion
-- =============================================================================
--
-- Las cinco funciones son SECURITY DEFINER. Hace falta, por dos razones:
--
-- 1. Recursion. Si tiene_permiso() fuera SECURITY INVOKER, leeria perfiles
--    con RLS activo, y la politica de perfiles llama a tiene_rol(), que lee
--    perfiles otra vez. PostgreSQL corta eso con un error de recursion
--    infinita. Como DEFINER corren con los permisos del dueno, que no pasa
--    por RLS, y el bucle no existe.
--
-- 2. Minimo privilegio. Son el unico camino por el que un cliente llega a
--    roles, permisos, usuarios_roles y roles_permisos. Gracias a eso esas
--    cuatro tablas no necesitan ni una politica ni un permiso para la API.
--
-- Todas llevan SET search_path = '' y nombres de esquema completos. Sin eso,
-- quien pueda crear un objeto en un esquema del search_path podria colar su
-- propia tabla "perfiles" y la funcion la leeria con permisos del dueno.
--
-- Ninguna acepta un id de usuario como parametro. La identidad sale siempre
-- de auth.uid(), que viene del JWT firmado. Si se pudiera pasar el id por
-- parametro, cualquiera comprobaria los permisos de otro y, peor, cualquier
-- futura llamada podria autorizarse haciendose pasar por otro.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- usuario_habilitado(): la cuenta de quien llama existe y esta habilitada.
-- -----------------------------------------------------------------------------
create or replace function public.usuario_habilitado()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.perfiles p
    where p.id = auth.uid()
      and p.habilitado
  );
$$;

comment on function public.usuario_habilitado() is
  'TRUE si quien llama tiene perfil y esta habilitado. FALSE sin sesion.';

-- -----------------------------------------------------------------------------
-- tiene_rol(clave_rol): rol asignado Y habilitado, con la cuenta habilitada.
-- -----------------------------------------------------------------------------
create or replace function public.tiene_rol(clave_rol text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.perfiles p
    join public.usuarios_roles ur on ur.usuario_id = p.id
    join public.roles r           on r.id = ur.rol_id
    where p.id = auth.uid()
      and p.habilitado
      and r.habilitado
      and r.clave = clave_rol
  );
$$;

comment on function public.tiene_rol(text) is
  'TRUE si quien llama tiene ese rol, el rol esta habilitado y su cuenta '
  'tambien.';

-- -----------------------------------------------------------------------------
-- tiene_permiso(clave_permiso): la cadena completa de autorizacion.
--
-- Esta es la funcion que deben llamar la API y Lambda cuando se integren, en
-- cada peticion. No deben fiarse de permisos copiados dentro del JWT: un
-- token emitido hace diez minutos no sabe que al usuario se le acaba de
-- retirar el permiso. Esta consulta si lo sabe.
-- -----------------------------------------------------------------------------
create or replace function public.tiene_permiso(clave_permiso text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.perfiles p
    join public.usuarios_roles ur  on ur.usuario_id = p.id
    join public.roles r            on r.id = ur.rol_id
    join public.roles_permisos rp  on rp.rol_id = r.id
    join public.permisos pe        on pe.id = rp.permiso_id
    where p.id = auth.uid()
      and p.habilitado
      and r.habilitado
      and pe.habilitado
      and pe.clave = clave_permiso
  );
$$;

comment on function public.tiene_permiso(text) is
  'Cadena completa: sesion -> perfil habilitado -> rol asignado -> rol '
  'habilitado -> permiso asociado -> permiso habilitado. Se consulta en cada '
  'peticion; no se cachea en el JWT.';

-- -----------------------------------------------------------------------------
-- mi_sesion(): todo lo que la app necesita saber de si misma, en una llamada.
--
-- Sustituye a cuatro consultas (perfil, roles, permisos, estado) por un
-- unico RPC. Ademas evita tener que exponer los catalogos: la app recibe las
-- claves de sus permisos sin poder leer la tabla permisos.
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
  'Perfil, roles y permisos de quien llama, en una sola llamada. Devuelve '
  'cero filas si no hay sesion o no hay perfil: la app debe tratar ese caso '
  'como "sin acceso", no como un error de red.';

-- -----------------------------------------------------------------------------
-- registrar_evento(): la unica via por la que un cliente escribe auditoria.
--
-- El cliente elige la accion y el contexto, nunca el actor. actor_id sale de
-- auth.uid() y actor_correo del correo del JWT. No hay parametro para
-- falsificarlos.
-- -----------------------------------------------------------------------------
create or replace function public.registrar_evento(
  p_accion       text,
  p_recurso      text    default null,
  p_resultado    text    default 'ok',
  p_detalles     jsonb   default '{}'::jsonb,
  p_solicitud_id text    default null
)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'registrar_evento requiere una sesion autenticada'
      using errcode = '42501';
  end if;

  -- Una identidad sin rol no puede ni escribir en el registro: asi no se
  -- puede llenar la tabla desde una cuenta recien creada y sin permisos.
  if not public.tiene_permiso('app.acceder') then
    raise exception 'registrar_evento requiere el permiso app.acceder'
      using errcode = '42501';
  end if;

  insert into public.auditoria (
    actor_id, actor_correo, accion, recurso, resultado, detalles, solicitud_id
  )
  values (
    auth.uid(),
    nullif(auth.jwt() ->> 'email', ''),
    p_accion,
    p_recurso,
    coalesce(p_resultado, 'ok'),
    coalesce(p_detalles, '{}'::jsonb),
    p_solicitud_id
  )
  returning id into v_id;

  return v_id;
end;
$$;

comment on function public.registrar_evento(text, text, text, jsonb, text) is
  'Inserta un evento de auditoria sellando la identidad con auth.uid(). El '
  'cliente no puede elegir el actor.';

-- -----------------------------------------------------------------------------
-- Privilegios de ejecucion.
--
-- Una funcion nueva da EXECUTE a PUBLIC por defecto, asi que hay que quitarlo
-- primero y conceder despues. Si solo se concediera, anon tambien podria
-- llamarlas (devolverian false, pero no hay razon para dejarle el telefono).
-- -----------------------------------------------------------------------------
revoke all on function public.usuario_habilitado() from public;
revoke all on function public.tiene_rol(text) from public;
revoke all on function public.tiene_permiso(text) from public;
revoke all on function public.mi_sesion() from public;
revoke all on function public.registrar_evento(text, text, text, jsonb, text)
  from public;

grant execute on function public.usuario_habilitado() to authenticated;
grant execute on function public.tiene_rol(text) to authenticated;
grant execute on function public.tiene_permiso(text) to authenticated;
grant execute on function public.mi_sesion() to authenticated;
grant execute on function public.registrar_evento(text, text, text, jsonb, text)
  to authenticated;

-- service_role las necesitara cuando la API y Lambda comprueben permisos.
grant execute on function public.usuario_habilitado() to service_role;
grant execute on function public.tiene_rol(text) to service_role;
grant execute on function public.tiene_permiso(text) to service_role;
grant execute on function public.mi_sesion() to service_role;
grant execute on function public.registrar_evento(text, text, text, jsonb, text)
  to service_role;
