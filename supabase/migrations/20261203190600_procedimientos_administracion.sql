-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 06 - Procedimientos privilegiados (esquema administracion)
-- =============================================================================
--
-- Estas funciones son las UNICAS que escriben en perfiles, usuarios_roles,
-- roles, permisos y roles_permisos.
--
-- No se les concede EXECUTE a nadie. Solo las ejecuta el dueno (postgres), es
-- decir: el editor SQL del panel de Supabase o una conexion directa con la
-- contrasena de la base. Ni la app, ni anon, ni authenticated, ni
-- service_role pueden llamarlas.
--
-- Por que funciones y no un INSERT a mano en la documentacion: cada una
-- comprueba lo que tiene que comprobar, falla con un mensaje claro cuando el
-- correo o el rol no existen, y deja rastro en auditoria. Un INSERT copiado
-- de un documento no hace ninguna de las tres cosas.
--
-- Cada funcion devuelve un texto con lo que hizo. Si se ejecuta en el editor
-- SQL, ese texto es la confirmacion de que paso lo que se esperaba.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Auxiliares
-- -----------------------------------------------------------------------------

create or replace function administracion.buscar_identidad(p_correo text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select u.id into v_id
  from auth.users u
  where lower(u.email) = lower(btrim(p_correo));

  if v_id is null then
    raise exception
      'No hay ninguna identidad con el correo "%". Creala primero en '
      'Authentication > Users del panel de Supabase.', p_correo
      using errcode = 'no_data_found';
  end if;

  return v_id;
end;
$$;

comment on function administracion.buscar_identidad(text) is
  'UUID de auth.users a partir del correo. Falla con mensaje claro si no '
  'existe. Solo lee auth.users; no la modifica.';

-- Para cuentas creadas en el panel ANTES de instalar el trigger de la
-- migracion 02: esas no tienen perfil. Crearlo aqui evita el error
-- desconcertante de "existe el usuario pero no se le puede asignar el rol".
create or replace function administracion.crear_perfil_si_falta(p_usuario_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.perfiles (id, habilitado)
  values (p_usuario_id, false)
  on conflict (id) do nothing;
$$;

comment on function administracion.crear_perfil_si_falta(uuid) is
  'Crea el perfil deshabilitado si no existe. Para identidades creadas antes '
  'de que existiera el trigger.';

-- Auditoria de las operaciones privilegiadas.
--
-- actor_id va en NULL porque un operador en el editor SQL no tiene identidad
-- de aplicacion: no hay JWT que leer. Lo honesto es dejarlo vacio y anotar en
-- detalles con que rol de base de datos se ejecuto, que eso si es verificable
-- (session_user no lo puede falsear quien llama a la funcion).
create or replace function administracion.anotar(
  p_accion    text,
  p_recurso   text,
  p_resultado text,
  p_detalles  jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.auditoria (
    actor_id, actor_correo, accion, recurso, resultado, detalles
  )
  values (
    null,
    null,
    p_accion,
    p_recurso,
    coalesce(p_resultado, 'ok'),
    coalesce(p_detalles, '{}'::jsonb)
      || jsonb_build_object('ejecutado_por', session_user, 'via', 'sql_privilegiado')
  );
end;
$$;

comment on function administracion.anotar(text, text, text, jsonb) is
  'Apunta en auditoria una operacion privilegiada, sin actor de aplicacion.';

-- -----------------------------------------------------------------------------
-- Habilitar / deshabilitar una cuenta
--
-- Esto es el corte de acceso inmediato. No depende de que caduque ningun
-- token: en cuanto habilitado pasa a false, usuario_habilitado(),
-- tiene_rol() y tiene_permiso() devuelven false en la siguiente peticion.
-- -----------------------------------------------------------------------------
create or replace function administracion.habilitar_cuenta(
  p_correo     text,
  p_habilitado boolean default true
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  v_id := administracion.buscar_identidad(p_correo);
  perform administracion.crear_perfil_si_falta(v_id);

  update public.perfiles
  set habilitado = p_habilitado
  where id = v_id;

  perform administracion.anotar(
    case when p_habilitado then 'administracion.habilitar_cuenta'
         else 'administracion.deshabilitar_cuenta' end,
    'perfiles/' || v_id::text,
    'ok',
    jsonb_build_object('correo', lower(btrim(p_correo)),
                       'habilitado', p_habilitado)
  );

  return format('Cuenta %s: habilitado = %s', lower(btrim(p_correo)), p_habilitado);
end;
$$;

-- -----------------------------------------------------------------------------
-- Asignar / retirar rol
-- -----------------------------------------------------------------------------
create or replace function administracion.asignar_rol(
  p_correo    text,
  p_clave_rol text default 'admin'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id     uuid;
  v_rol_id uuid;
begin
  v_id := administracion.buscar_identidad(p_correo);
  perform administracion.crear_perfil_si_falta(v_id);

  select r.id into v_rol_id from public.roles r where r.clave = p_clave_rol;
  if v_rol_id is null then
    raise exception 'No existe el rol "%".', p_clave_rol
      using errcode = 'no_data_found';
  end if;

  -- asignado_por queda en NULL: lo hizo un operador, no un usuario de la app.
  -- La restriccion usuarios_roles_sin_autoasignacion no se dispara con NULL.
  insert into public.usuarios_roles (usuario_id, rol_id, asignado_por)
  values (v_id, v_rol_id, null)
  on conflict (usuario_id, rol_id) do nothing;

  perform administracion.anotar(
    'administracion.asignar_rol',
    'usuarios_roles/' || v_id::text,
    'ok',
    jsonb_build_object('correo', lower(btrim(p_correo)), 'rol', p_clave_rol)
  );

  return format('Rol "%s" asignado a %s', p_clave_rol, lower(btrim(p_correo)));
end;
$$;

create or replace function administracion.retirar_rol(
  p_correo    text,
  p_clave_rol text default 'admin'
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id      uuid;
  v_borrado integer;
begin
  v_id := administracion.buscar_identidad(p_correo);

  delete from public.usuarios_roles ur
  using public.roles r
  where ur.rol_id = r.id
    and ur.usuario_id = v_id
    and r.clave = p_clave_rol;

  get diagnostics v_borrado = row_count;

  perform administracion.anotar(
    'administracion.retirar_rol',
    'usuarios_roles/' || v_id::text,
    case when v_borrado > 0 then 'ok' else 'denegado' end,
    jsonb_build_object('correo', lower(btrim(p_correo)),
                       'rol', p_clave_rol,
                       'filas', v_borrado)
  );

  if v_borrado = 0 then
    return format('%s no tenia el rol "%s". No se cambio nada.',
                  lower(btrim(p_correo)), p_clave_rol);
  end if;

  return format('Rol "%s" retirado a %s', p_clave_rol, lower(btrim(p_correo)));
end;
$$;

-- -----------------------------------------------------------------------------
-- Conceder / revocar un permiso a un rol
-- -----------------------------------------------------------------------------
create or replace function administracion.conceder_permiso_a_rol(
  p_clave_rol     text,
  p_clave_permiso text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rol_id     uuid;
  v_permiso_id uuid;
begin
  select r.id into v_rol_id from public.roles r where r.clave = p_clave_rol;
  if v_rol_id is null then
    raise exception 'No existe el rol "%".', p_clave_rol using errcode = 'no_data_found';
  end if;

  select pe.id into v_permiso_id from public.permisos pe where pe.clave = p_clave_permiso;
  if v_permiso_id is null then
    raise exception 'No existe el permiso "%".', p_clave_permiso using errcode = 'no_data_found';
  end if;

  insert into public.roles_permisos (rol_id, permiso_id)
  values (v_rol_id, v_permiso_id)
  on conflict (rol_id, permiso_id) do nothing;

  perform administracion.anotar(
    'administracion.conceder_permiso_a_rol',
    'roles_permisos/' || p_clave_rol,
    'ok',
    jsonb_build_object('rol', p_clave_rol, 'permiso', p_clave_permiso)
  );

  return format('Permiso "%s" concedido al rol "%s"', p_clave_permiso, p_clave_rol);
end;
$$;

create or replace function administracion.revocar_permiso_de_rol(
  p_clave_rol     text,
  p_clave_permiso text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_borrado integer;
begin
  delete from public.roles_permisos rp
  using public.roles r, public.permisos pe
  where rp.rol_id = r.id
    and rp.permiso_id = pe.id
    and r.clave = p_clave_rol
    and pe.clave = p_clave_permiso;

  get diagnostics v_borrado = row_count;

  perform administracion.anotar(
    'administracion.revocar_permiso_de_rol',
    'roles_permisos/' || p_clave_rol,
    case when v_borrado > 0 then 'ok' else 'denegado' end,
    jsonb_build_object('rol', p_clave_rol, 'permiso', p_clave_permiso,
                       'filas', v_borrado)
  );

  if v_borrado = 0 then
    return format('El rol "%s" no tenia el permiso "%s". No se cambio nada.',
                  p_clave_rol, p_clave_permiso);
  end if;

  return format('Permiso "%s" revocado al rol "%s". Efecto inmediato para '
                'todos los usuarios con ese rol.', p_clave_permiso, p_clave_rol);
end;
$$;

-- -----------------------------------------------------------------------------
-- Frenos de emergencia: apagar un rol entero o un permiso para todo el mundo
-- -----------------------------------------------------------------------------
create or replace function administracion.habilitar_rol(
  p_clave_rol  text,
  p_habilitado boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_filas integer;
begin
  update public.roles set habilitado = p_habilitado where clave = p_clave_rol;
  get diagnostics v_filas = row_count;

  if v_filas = 0 then
    raise exception 'No existe el rol "%".', p_clave_rol using errcode = 'no_data_found';
  end if;

  perform administracion.anotar(
    'administracion.habilitar_rol', 'roles/' || p_clave_rol, 'ok',
    jsonb_build_object('rol', p_clave_rol, 'habilitado', p_habilitado)
  );

  return format('Rol "%s": habilitado = %s', p_clave_rol, p_habilitado);
end;
$$;

create or replace function administracion.habilitar_permiso(
  p_clave_permiso text,
  p_habilitado    boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_filas integer;
begin
  update public.permisos set habilitado = p_habilitado where clave = p_clave_permiso;
  get diagnostics v_filas = row_count;

  if v_filas = 0 then
    raise exception 'No existe el permiso "%".', p_clave_permiso using errcode = 'no_data_found';
  end if;

  perform administracion.anotar(
    'administracion.habilitar_permiso', 'permisos/' || p_clave_permiso, 'ok',
    jsonb_build_object('permiso', p_clave_permiso, 'habilitado', p_habilitado)
  );

  return format('Permiso "%s": habilitado = %s. Afecta a todos los roles.',
                p_clave_permiso, p_habilitado);
end;
$$;

-- -----------------------------------------------------------------------------
-- Comprobar el estado de una cuenta
--
-- Es el paso de verificacion del procedimiento de alta: si esto sale como se
-- espera, la cuenta funciona. Si no, dice exactamente que falta.
-- -----------------------------------------------------------------------------
create or replace function administracion.estado_cuenta(p_correo text)
returns table (
  correo             text,
  usuario_id         uuid,
  tiene_perfil       boolean,
  nombre_completo    text,
  habilitado         boolean,
  correo_confirmado  timestamptz,
  factores_mfa       integer,
  roles              text[],
  permisos           text[]
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id  uuid;
  v_mfa integer;
begin
  v_id := administracion.buscar_identidad(p_correo);

  -- auth.mfa_factors la administra Supabase, no nosotros. Si algun dia cambia
  -- de forma, preferimos devolver NULL en esta columna antes que romper toda
  -- la comprobacion de estado.
  begin
    select count(*)::integer into v_mfa
    from auth.mfa_factors f
    where f.user_id = v_id and f.status = 'verified';
  exception when others then
    v_mfa := null;
  end;

  return query
  select
    lower(btrim(p_correo)),
    v_id,
    (p.id is not null),
    p.nombre_completo,
    coalesce(p.habilitado, false),
    u.email_confirmed_at,
    v_mfa,
    coalesce((
      select array_agg(r.clave order by r.clave)
      from public.usuarios_roles ur
      join public.roles r on r.id = ur.rol_id
      where ur.usuario_id = v_id
    ), '{}'::text[]),
    coalesce((
      select array_agg(distinct pe.clave order by pe.clave)
      from public.usuarios_roles ur
      join public.roles r           on r.id = ur.rol_id
      join public.roles_permisos rp on rp.rol_id = r.id
      join public.permisos pe       on pe.id = rp.permiso_id
      where ur.usuario_id = v_id
        and r.habilitado
        and pe.habilitado
    ), '{}'::text[])
  from auth.users u
  left join public.perfiles p on p.id = u.id
  where u.id = v_id;
end;
$$;

comment on function administracion.estado_cuenta(text) is
  'Radiografia de una cuenta: perfil, habilitado, correo confirmado, factores '
  'MFA verificados, roles y permisos efectivos. Para verificar un alta.';

-- -----------------------------------------------------------------------------
-- Privilegios: a nadie.
--
-- Al no conceder EXECUTE, solo el dueno de las funciones (postgres) puede
-- ejecutarlas. Eso es el editor SQL del panel o una conexion directa.
-- -----------------------------------------------------------------------------
do $$
declare
  v_fn record;
begin
  for v_fn in
    select p.oid::regprocedure as firma
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'administracion'
  loop
    execute format('revoke all on function %s from public', v_fn.firma);
    execute format('revoke all on function %s from anon, authenticated, service_role',
                   v_fn.firma);
  end loop;
end;
$$;
