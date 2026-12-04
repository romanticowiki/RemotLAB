-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- Pruebas de seguridad del RBAC y de las politicas RLS
-- =============================================================================
--
--   !!  EJECUTAR SOLO EN LA BASE LOCAL (supabase start) O EN UNA RAMA  !!
--
-- El guion crea identidades de prueba en auth.users y las deja dentro de una
-- transaccion que termina en ROLLBACK: al acabar no queda nada. Pero si se
-- ejecuta contra el proyecto de produccion y la sesion se corta por la mitad,
-- las filas de prueba podrian quedarse. No merece la pena el riesgo.
--
-- Como se ejecuta:
--
--   supabase start
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/seguridad_rbac.sql
--
-- Que esperar: una linea "OK" por caso y al final "TODAS LAS PRUEBAS PASARON".
-- Si algo falla, psql aborta con el numero de caso en el mensaje.
--
-- -----------------------------------------------------------------------------
-- Por que las pruebas cambian de rol
--
-- Correr como postgres no prueba casi nada: postgres es el dueno, se salta
-- RLS y tiene todos los permisos. Los casos que comprueban RLS y privilegios
-- hacen SET LOCAL ROLE a anon o authenticated, que es lo que de verdad usa la
-- API de Supabase.
--
-- Dato que conviene entender: auth.uid() no lee el rol de PostgreSQL, lee la
-- variable request.jwt.claims. Por eso los casos que solo comprueban la
-- cadena de autorizacion (tiene_permiso) no necesitan cambiar de rol, y los
-- que comprueban quien puede leer o escribir una tabla, si.
-- =============================================================================

-- El fichero lleva su propio BEGIN y su ROLLBACK, asi que tambien se puede
-- pegar entero en el editor SQL de una base local. No lleva metacomandos de
-- psql por eso mismo.

begin;

-- -----------------------------------------------------------------------------
-- Identidades de prueba
--
-- Si este INSERT falla porque auth.users cambio de forma, crea cuatro usuarios
-- a mano en el panel y sustituye los UUID de abajo por los suyos.
-- -----------------------------------------------------------------------------
insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at, raw_user_meta_data
)
values
  ('11111111-1111-4111-8111-111111111111',
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
   'prueba.admin@uteq.edu.mx', 'hash-de-prueba-nunca-se-verifica',
   now(), now(), now(), '{"nombre_completo": "Prueba Admin"}'::jsonb),

  ('22222222-2222-4222-8222-222222222222',
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
   'prueba.sinrol@uteq.edu.mx', 'hash-de-prueba-nunca-se-verifica',
   now(), now(), now(), null),

  ('33333333-3333-4333-8333-333333333333',
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
   'prueba.sinperfil@uteq.edu.mx', 'hash-de-prueba-nunca-se-verifica',
   now(), now(), now(), null),

  ('44444444-4444-4444-8444-444444444444',
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
   'prueba.suspendido@uteq.edu.mx', 'hash-de-prueba-nunca-se-verifica',
   now(), now(), now(), null);

-- -----------------------------------------------------------------------------
-- Caso 0: el trigger creo los cuatro perfiles, deshabilitados y sin rol.
-- -----------------------------------------------------------------------------
do $$
declare
  v_perfiles  integer;
  v_habilitados integer;
  v_roles     integer;
  v_nombre    text;
begin
  select count(*) into v_perfiles from public.perfiles
   where id::text like '1111%' or id::text like '2222%'
      or id::text like '3333%' or id::text like '4444%';

  select count(*) into v_habilitados from public.perfiles
   where habilitado
     and (id::text like '1111%' or id::text like '2222%'
       or id::text like '3333%' or id::text like '4444%');

  select count(*) into v_roles from public.usuarios_roles
   where usuario_id::text like '1111%' or usuario_id::text like '2222%'
      or usuario_id::text like '3333%' or usuario_id::text like '4444%';

  select nombre_completo into v_nombre from public.perfiles
   where id = '11111111-1111-4111-8111-111111111111';

  if v_perfiles <> 4 then
    raise exception 'FALLO C0: el trigger creo % perfiles de 4', v_perfiles;
  end if;
  if v_habilitados <> 0 then
    raise exception 'FALLO C0: % perfiles nuevos nacieron habilitados', v_habilitados;
  end if;
  if v_roles <> 0 then
    raise exception 'FALLO C0: un perfil nuevo nacio con rol';
  end if;
  if v_nombre is distinct from 'Prueba Admin' then
    raise exception 'FALLO C0: el nombre no se tomo de raw_user_meta_data (vino "%")', v_nombre;
  end if;

  raise notice 'OK   C0  identidad nueva = perfil deshabilitado, sin rol';
end;
$$;

-- -----------------------------------------------------------------------------
-- Preparacion: U1 y U4 reciben el rol admin. Solo U1 queda habilitado.
-- -----------------------------------------------------------------------------
select administracion.asignar_rol('prueba.admin@uteq.edu.mx', 'admin');
select administracion.habilitar_cuenta('prueba.admin@uteq.edu.mx', true);

select administracion.asignar_rol('prueba.suspendido@uteq.edu.mx', 'admin');
-- a proposito NO se habilita

select administracion.habilitar_cuenta('prueba.sinrol@uteq.edu.mx', true);
-- habilitado pero sin rol

delete from public.perfiles where id = '33333333-3333-4333-8333-333333333333';
-- autenticado pero sin perfil

-- =============================================================================
-- Casos de la cadena de autorizacion
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Caso 1: sin sesion (ninguna reclamacion de JWT) -> todo denegado.
-- -----------------------------------------------------------------------------
do $$
begin
  perform set_config('request.jwt.claims', '', true);

  if auth.uid() is not null then
    raise exception 'FALLO C1: auth.uid() devolvio algo sin sesion';
  end if;
  if public.usuario_habilitado() then
    raise exception 'FALLO C1: usuario_habilitado() sin sesion';
  end if;
  if public.tiene_rol('admin') then
    raise exception 'FALLO C1: tiene_rol() sin sesion';
  end if;
  if public.tiene_permiso('app.acceder') then
    raise exception 'FALLO C1: tiene_permiso() sin sesion';
  end if;

  raise notice 'OK   C1  sin sesion: acceso denegado';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 2: autenticado pero sin perfil -> denegado.
-- -----------------------------------------------------------------------------
do $$
begin
  perform set_config('request.jwt.claims',
    '{"sub":"33333333-3333-4333-8333-333333333333","email":"prueba.sinperfil@uteq.edu.mx","role":"authenticated"}',
    true);

  if public.usuario_habilitado() then
    raise exception 'FALLO C2: sin perfil y habilitado';
  end if;
  if public.tiene_permiso('app.acceder') then
    raise exception 'FALLO C2: sin perfil y con permiso';
  end if;
  if exists (select 1 from public.mi_sesion()) then
    raise exception 'FALLO C2: mi_sesion() devolvio fila sin perfil';
  end if;

  raise notice 'OK   C2  autenticado sin perfil: acceso denegado';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 3: autenticado, habilitado, pero sin rol -> denegado.
--
-- Este es el caso importante: crear una identidad en Supabase Auth no da
-- privilegios. Ni habilitar la cuenta los da por si solo.
-- -----------------------------------------------------------------------------
do $$
declare
  v_permisos text[];
begin
  perform set_config('request.jwt.claims',
    '{"sub":"22222222-2222-4222-8222-222222222222","email":"prueba.sinrol@uteq.edu.mx","role":"authenticated"}',
    true);

  if not public.usuario_habilitado() then
    raise exception 'FALLO C3: la cuenta deberia estar habilitada';
  end if;
  if public.tiene_rol('admin') then
    raise exception 'FALLO C3: tiene rol admin sin que se le asignara';
  end if;
  if public.tiene_permiso('app.acceder') then
    raise exception 'FALLO C3: tiene permisos sin rol';
  end if;

  select permisos into v_permisos from public.mi_sesion();
  if coalesce(array_length(v_permisos, 1), 0) <> 0 then
    raise exception 'FALLO C3: mi_sesion() devolvio permisos: %', v_permisos;
  end if;

  raise notice 'OK   C3  habilitado sin rol: cero permisos';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 4: administrador habilitado -> el conjunto exacto de 12 permisos.
-- -----------------------------------------------------------------------------
do $$
declare
  v_permisos text[];
  v_roles    text[];
  v_clave    text;
  v_esperado text[] := array[
    'app.acceder', 'auditoria.consultar', 'avisos.reconocer',
    'escritorios.observar', 'infraestructura.apagar',
    'infraestructura.consultar', 'infraestructura.encender',
    'infraestructura.reiniciar', 'sesiones.congelar',
    'sesiones.descongelar', 'sesiones.expulsar', 'sesiones.readmitir'];
begin
  perform set_config('request.jwt.claims',
    '{"sub":"11111111-1111-4111-8111-111111111111","email":"prueba.admin@uteq.edu.mx","role":"authenticated"}',
    true);

  if not public.usuario_habilitado() then
    raise exception 'FALLO C4: el admin no sale habilitado';
  end if;
  if not public.tiene_rol('admin') then
    raise exception 'FALLO C4: el admin no tiene el rol admin';
  end if;

  foreach v_clave in array v_esperado
  loop
    if not public.tiene_permiso(v_clave) then
      raise exception 'FALLO C4: el admin no tiene el permiso %', v_clave;
    end if;
  end loop;

  -- El conjunto tiene que ser EXACTO, no un numero: asi detecta tanto un
  -- permiso que falte como uno de mas, y no se rompe al ampliar el catalogo
  -- (basta con actualizar v_esperado).
  select roles, permisos into v_roles, v_permisos from public.mi_sesion();
  if v_roles <> array['admin'] then
    raise exception 'FALLO C4: mi_sesion().roles = %', v_roles;
  end if;
  if (select array_agg(x order by x) from unnest(v_permisos) x)
     is distinct from (select array_agg(x order by x) from unnest(v_esperado) x) then
    raise exception 'FALLO C4: mi_sesion().permisos = % y se esperaba %',
      v_permisos, v_esperado;
  end if;
  if public.tiene_permiso('inventado.permiso') then
    raise exception 'FALLO C4: concedio un permiso que no existe';
  end if;

  raise notice 'OK   C4  admin habilitado: los 12 permisos esperados, y nada mas';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 21: el catalogo de permisos y el del rol admin son exactamente los 12.
-- -----------------------------------------------------------------------------
do $$
declare
  v_esperado text[] := array[
    'app.acceder', 'auditoria.consultar', 'avisos.reconocer',
    'escritorios.observar', 'infraestructura.apagar',
    'infraestructura.consultar', 'infraestructura.encender',
    'infraestructura.reiniciar', 'sesiones.congelar',
    'sesiones.descongelar', 'sesiones.expulsar', 'sesiones.readmitir'];
  v_catalogo text[];
  v_admin    text[];
begin
  select array_agg(clave order by clave) into v_catalogo from public.permisos;

  select array_agg(pe.clave order by pe.clave) into v_admin
  from public.roles r
  join public.roles_permisos rp on rp.rol_id = r.id
  join public.permisos pe on pe.id = rp.permiso_id
  where r.clave = 'admin';

  if v_catalogo is distinct from v_esperado then
    raise exception 'FALLO C21: catalogo = % y se esperaba %', v_catalogo, v_esperado;
  end if;
  if v_admin is distinct from v_esperado then
    raise exception 'FALLO C21: permisos de admin = % y se esperaba %', v_admin, v_esperado;
  end if;

  raise notice 'OK   C21 catalogo y rol admin: exactamente los 12 permisos';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 5: administrador deshabilitado -> denegado, aunque conserve el rol.
--
-- Es el corte de acceso que no depende de que caduque el token.
-- -----------------------------------------------------------------------------
do $$
begin
  perform set_config('request.jwt.claims',
    '{"sub":"44444444-4444-4444-8444-444444444444","email":"prueba.suspendido@uteq.edu.mx","role":"authenticated"}',
    true);

  if public.usuario_habilitado() then
    raise exception 'FALLO C5: cuenta deshabilitada sale habilitada';
  end if;
  if public.tiene_rol('admin') then
    raise exception 'FALLO C5: cuenta deshabilitada conserva el rol efectivo';
  end if;
  if public.tiene_permiso('infraestructura.apagar') then
    raise exception 'FALLO C5: cuenta deshabilitada conserva permisos';
  end if;

  raise notice 'OK   C5  cuenta deshabilitada: denegado con rol asignado';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 22: mi_sesion() responde lo mismo que tiene_rol() y tiene_permiso().
--
-- Positivo: la cuenta habilitada recibe su rol y sus 12 permisos.
-- Negativo: la cuenta deshabilitada, que SIGUE teniendo el rol asignado en
-- usuarios_roles, recibe su fila con habilitado = false y roles y permisos
-- vacios. Antes de la migracion 09 los roles salian llenos, y ninguna prueba
-- lo miraba porque C5 solo llamaba a tiene_rol() y tiene_permiso().
-- -----------------------------------------------------------------------------
do $$
declare
  v_filas    integer;
  v_habil    boolean;
  v_roles    text[];
  v_permisos text[];
  v_esperado text[] := array[
    'app.acceder', 'auditoria.consultar', 'avisos.reconocer',
    'escritorios.observar', 'infraestructura.apagar',
    'infraestructura.consultar', 'infraestructura.encender',
    'infraestructura.reiniciar', 'sesiones.congelar',
    'sesiones.descongelar', 'sesiones.expulsar', 'sesiones.readmitir'];
begin
  -- Positiva: cuenta habilitada.
  perform set_config('request.jwt.claims',
    '{"sub":"11111111-1111-4111-8111-111111111111","email":"prueba.admin@uteq.edu.mx","role":"authenticated"}',
    true);
  select count(*), bool_and(habilitado), min(roles), min(permisos)
    into v_filas, v_habil, v_roles, v_permisos
    from public.mi_sesion();
  if v_filas <> 1 or not v_habil then
    raise exception 'FALLO C22: la cuenta habilitada no recibio su fila habilitada';
  end if;
  if v_roles is distinct from array['admin'] then
    raise exception 'FALLO C22: roles de la cuenta habilitada = %', v_roles;
  end if;
  if cardinality(v_permisos) <> 12
     or (select array_agg(x order by x) from unnest(v_permisos) x)
        is distinct from (select array_agg(x order by x) from unnest(v_esperado) x) then
    raise exception 'FALLO C22: permisos de la cuenta habilitada = %', v_permisos;
  end if;

  -- Negativa: cuenta deshabilitada. Se comprueba antes que el rol sigue
  -- asignado, para que la prueba no pase por vacia.
  if not exists (select 1
                 from public.usuarios_roles ur
                 join public.roles r on r.id = ur.rol_id
                 where ur.usuario_id = '44444444-4444-4444-8444-444444444444'
                   and r.clave = 'admin' and r.habilitado) then
    raise exception 'FALLO C22: la preparacion cambio, la cuenta suspendida ya no tiene el rol';
  end if;
  perform set_config('request.jwt.claims',
    '{"sub":"44444444-4444-4444-8444-444444444444","email":"prueba.suspendido@uteq.edu.mx","role":"authenticated"}',
    true);
  select count(*), bool_or(habilitado), min(roles), min(permisos)
    into v_filas, v_habil, v_roles, v_permisos
    from public.mi_sesion();
  if v_filas <> 1 then
    raise exception 'FALLO C22: la cuenta deshabilitada debia recibir su fila, recibio %', v_filas;
  end if;
  if v_habil then
    raise exception 'FALLO C22: la fila de la cuenta deshabilitada dice habilitado = true';
  end if;
  if cardinality(v_roles) <> 0 then
    raise exception 'FALLO C22: la cuenta deshabilitada recibio roles: %', v_roles;
  end if;
  if cardinality(v_permisos) <> 0 then
    raise exception 'FALLO C22: la cuenta deshabilitada recibio permisos: %', v_permisos;
  end if;
  -- Y coincide con lo que dicen las otras dos funciones.
  if public.tiene_rol('admin') or public.tiene_permiso('app.acceder') then
    raise exception 'FALLO C22: tiene_rol/tiene_permiso discrepan de mi_sesion()';
  end if;

  raise notice 'OK   C22 mi_sesion(): habilitada = rol y 12 permisos; deshabilitada = nada';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 6: rol deshabilitado -> todos sus usuarios pierden los permisos.
-- -----------------------------------------------------------------------------
select administracion.habilitar_rol('admin', false);

do $$
begin
  perform set_config('request.jwt.claims',
    '{"sub":"11111111-1111-4111-8111-111111111111","email":"prueba.admin@uteq.edu.mx","role":"authenticated"}',
    true);

  if public.tiene_rol('admin') then
    raise exception 'FALLO C6: el rol deshabilitado sigue contando';
  end if;
  if public.tiene_permiso('app.acceder') then
    raise exception 'FALLO C6: el rol deshabilitado sigue dando permisos';
  end if;

  raise notice 'OK   C6  rol deshabilitado: denegado';
end;
$$;

select administracion.habilitar_rol('admin', true);

-- -----------------------------------------------------------------------------
-- Caso 7: permiso deshabilitado -> se niega a todo el mundo.
-- -----------------------------------------------------------------------------
select administracion.habilitar_permiso('infraestructura.apagar', false);

do $$
begin
  if public.tiene_permiso('infraestructura.apagar') then
    raise exception 'FALLO C7: el permiso deshabilitado sigue concediendose';
  end if;
  if not public.tiene_permiso('infraestructura.encender') then
    raise exception 'FALLO C7: deshabilitar un permiso afecto a otro';
  end if;

  raise notice 'OK   C7  permiso deshabilitado: denegado, y solo ese';
end;
$$;

select administracion.habilitar_permiso('infraestructura.apagar', true);

-- -----------------------------------------------------------------------------
-- Caso 8: permiso retirado del rol -> denegado al instante.
-- -----------------------------------------------------------------------------
select administracion.revocar_permiso_de_rol('admin', 'infraestructura.apagar');

do $$
begin
  if public.tiene_permiso('infraestructura.apagar') then
    raise exception 'FALLO C8: permiso retirado del rol y sigue concediendose';
  end if;
  if not public.tiene_permiso('infraestructura.reiniciar') then
    raise exception 'FALLO C8: retirar un permiso afecto a otro';
  end if;

  raise notice 'OK   C8  permiso retirado del rol: denegado';
end;
$$;

select administracion.conceder_permiso_a_rol('admin', 'infraestructura.apagar');

-- =============================================================================
-- Casos de RLS y privilegios: aqui si hace falta cambiar de rol
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Caso 9: anon no llega a ninguna tabla administrativa.
-- -----------------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);
set local role anon;

do $$
declare
  v_tabla text;
  v_paso  boolean;
begin
  foreach v_tabla in array array[
    'perfiles', 'roles', 'permisos', 'usuarios_roles', 'roles_permisos', 'auditoria']
  loop
    v_paso := false;
    begin
      execute format('select count(*) from public.%I', v_tabla);
      v_paso := true;
    exception when others then
      if sqlstate <> '42501' then
        raise exception 'FALLO C9 (%): se esperaba 42501 y llego % - %',
          v_tabla, sqlstate, sqlerrm;
      end if;
    end;

    if v_paso then
      raise exception 'FALLO C9: anon pudo consultar public.%', v_tabla;
    end if;
  end loop;

  raise notice 'OK   C9  anon: sin acceso a las 6 tablas';
end;
$$;

reset role;

-- -----------------------------------------------------------------------------
-- Caso 10: un administrador autenticado ve su perfil, pero no los catalogos.
--
-- Los catalogos no se leen por la API: solo los leen las funciones de
-- autorizacion, que son SECURITY DEFINER.
-- -----------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"11111111-1111-4111-8111-111111111111","email":"prueba.admin@uteq.edu.mx","role":"authenticated"}',
  true);
set local role authenticated;

do $$
declare
  v_filas integer;
  v_tabla text;
  v_paso  boolean;
begin
  select count(*) into v_filas from public.perfiles;
  if v_filas = 0 then
    raise exception 'FALLO C10: el admin no puede ver ni su propio perfil';
  end if;

  foreach v_tabla in array array['roles', 'permisos', 'usuarios_roles', 'roles_permisos']
  loop
    v_paso := false;
    begin
      execute format('select count(*) from public.%I', v_tabla);
      v_paso := true;
    exception when others then
      if sqlstate <> '42501' then
        raise exception 'FALLO C10 (%): se esperaba 42501 y llego %', v_tabla, sqlstate;
      end if;
    end;
    if v_paso then
      raise exception 'FALLO C10: authenticated pudo leer public.%', v_tabla;
    end if;
  end loop;

  raise notice 'OK   C10 admin: ve perfiles (% filas), no ve los catalogos', v_filas;
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 11: nadie se asigna un rol a si mismo.
-- -----------------------------------------------------------------------------
do $$
declare
  v_paso boolean := false;
begin
  begin
    insert into public.usuarios_roles (usuario_id, rol_id)
    values (auth.uid(), '00000000-0000-4000-8000-0000000000aa');
    v_paso := true;
  exception when others then
    if sqlstate <> '42501' then
      raise exception 'FALLO C11: se esperaba 42501 y llego % - %', sqlstate, sqlerrm;
    end if;
  end;

  if v_paso then
    raise exception 'FALLO C11: un usuario pudo asignarse un rol';
  end if;

  raise notice 'OK   C11 usuario no puede asignarse un rol';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 12: nadie se concede un permiso.
-- -----------------------------------------------------------------------------
do $$
declare
  v_paso boolean := false;
begin
  begin
    insert into public.roles_permisos (rol_id, permiso_id)
    values ('00000000-0000-4000-8000-0000000000aa',
            '00000000-0000-4000-8000-0000000000bb');
    v_paso := true;
  exception when others then
    if sqlstate <> '42501' then
      raise exception 'FALLO C12: se esperaba 42501 y llego % - %', sqlstate, sqlerrm;
    end if;
  end;

  if v_paso then
    raise exception 'FALLO C12: un usuario pudo concederse un permiso';
  end if;

  raise notice 'OK   C12 usuario no puede modificar roles_permisos';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 13: nadie habilita su propia cuenta ni toca su perfil.
-- -----------------------------------------------------------------------------
do $$
declare
  v_paso boolean := false;
begin
  begin
    update public.perfiles set habilitado = true where id = auth.uid();
    v_paso := true;
  exception when others then
    if sqlstate <> '42501' then
      raise exception 'FALLO C13: se esperaba 42501 y llego % - %', sqlstate, sqlerrm;
    end if;
  end;

  if v_paso then
    raise exception 'FALLO C13: un usuario pudo modificar su perfil';
  end if;

  raise notice 'OK   C13 usuario no puede habilitarse ni editar su perfil';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 14: nadie escribe en auditoria a mano, ni la modifica, ni la borra.
-- -----------------------------------------------------------------------------
do $$
declare
  v_sql  text;
  v_paso boolean;
begin
  foreach v_sql in array array[
    'insert into public.auditoria (actor_id, accion) values (null, ''evento.falso'')',
    'update public.auditoria set accion = ''alterado''',
    'delete from public.auditoria']
  loop
    v_paso := false;
    begin
      execute v_sql;
      v_paso := true;
    exception when others then
      if sqlstate <> '42501' then
        raise exception 'FALLO C14: se esperaba 42501 y llego % - % (%)',
          sqlstate, sqlerrm, v_sql;
      end if;
    end;
    if v_paso then
      raise exception 'FALLO C14: se permitio -> %', v_sql;
    end if;
  end loop;

  raise notice 'OK   C14 auditoria: ni insertar a mano, ni modificar, ni borrar';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 15: registrar_evento() sella la identidad.
--
-- El cliente elige la accion. El actor lo pone auth.uid(). No hay parametro
-- para falsificarlo.
-- -----------------------------------------------------------------------------
do $$
declare
  v_id    uuid;
  v_actor uuid;
  v_correo text;
begin
  v_id := public.registrar_evento(
    'prueba.evento', 'ec2/i-prueba', 'ok',
    jsonb_build_object('quien', 'MENTIRA: el cliente dice que es otro'));

  select actor_id, actor_correo into v_actor, v_correo
  from public.auditoria where id = v_id;

  if v_actor <> auth.uid() then
    raise exception 'FALLO C15: el actor no es auth.uid() (vino %)', v_actor;
  end if;
  if v_correo <> 'prueba.admin@uteq.edu.mx' then
    raise exception 'FALLO C15: el correo del actor no sale del JWT (vino %)', v_correo;
  end if;

  raise notice 'OK   C15 registrar_evento sella actor y correo desde el JWT';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 16: la auditoria se lee solo con auditoria.consultar.
-- -----------------------------------------------------------------------------
do $$
declare
  v_con_permiso integer;
begin
  select count(*) into v_con_permiso from public.auditoria;
  if v_con_permiso = 0 then
    raise exception 'FALLO C16: el admin con auditoria.consultar no ve nada';
  end if;
  raise notice 'OK   C16 admin con auditoria.consultar ve % eventos', v_con_permiso;
end;
$$;

reset role;

select administracion.revocar_permiso_de_rol('admin', 'auditoria.consultar');

set local role authenticated;

do $$
declare
  v_sin_permiso integer;
begin
  select count(*) into v_sin_permiso from public.auditoria;
  if v_sin_permiso <> 0 then
    raise exception 'FALLO C16: sin el permiso se ven % filas', v_sin_permiso;
  end if;
  raise notice 'OK   C16 sin auditoria.consultar: 0 filas (RLS filtra, no falla)';
end;
$$;

reset role;

select administracion.conceder_permiso_a_rol('admin', 'auditoria.consultar');

-- -----------------------------------------------------------------------------
-- Caso 17: un usuario que no es admin ve solo su fila de perfiles.
-- -----------------------------------------------------------------------------
select set_config('request.jwt.claims',
  '{"sub":"22222222-2222-4222-8222-222222222222","email":"prueba.sinrol@uteq.edu.mx","role":"authenticated"}',
  true);
set local role authenticated;

do $$
declare
  v_filas integer;
  v_id    uuid;
begin
  select count(*) into v_filas from public.perfiles;
  if v_filas <> 1 then
    raise exception 'FALLO C17: un usuario sin rol ve % filas de perfiles', v_filas;
  end if;

  select id into v_id from public.perfiles;
  if v_id <> auth.uid() then
    raise exception 'FALLO C17: la fila que ve no es la suya';
  end if;

  raise notice 'OK   C17 sin rol admin: solo su propia fila de perfiles';
end;
$$;

reset role;

-- -----------------------------------------------------------------------------
-- Caso 18: ningun procedimiento administrativo es alcanzable desde la API.
-- -----------------------------------------------------------------------------
do $$
declare
  v_expuestas text;
begin
  select string_agg(p.oid::regprocedure::text, ', ')
  into v_expuestas
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'administracion'
    and (
      has_function_privilege('anon', p.oid, 'execute')
      or has_function_privilege('authenticated', p.oid, 'execute')
      or has_function_privilege('service_role', p.oid, 'execute')
    );

  if v_expuestas is not null then
    raise exception 'FALLO C18: la API puede ejecutar %', v_expuestas;
  end if;

  if has_schema_privilege('authenticated', 'administracion', 'usage') then
    raise exception 'FALLO C18: authenticated tiene USAGE sobre administracion';
  end if;

  raise notice 'OK   C18 esquema administracion: inalcanzable desde la API';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 19: la EC2 apagada no afecta a nada de esto.
--
-- No se puede apagar una EC2 desde SQL, asi que lo que se comprueba es la
-- afirmacion que esta detras: que ninguna funcion de este diseno sale a la
-- red. Si alguien anade manana una llamada HTTP a la API del laboratorio
-- dentro de una funcion de autorizacion, la dependencia circular vuelve y
-- esta prueba lo caza.
-- -----------------------------------------------------------------------------
do $$
declare
  v_sospechosas text;
begin
  -- Solo se busca lo que de verdad sale a la red: una llamada HTTP. No se
  -- buscan palabras como "ec2" o "aulasremotas", que pueden aparecer sin mas
  -- en un comentario y darian un fallo falso.
  select string_agg(p.proname, ', ')
  into v_sospechosas
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'administracion')
    and p.prosrc ~* '(net\.http_(get|post)|\mhttp_(get|post)\s*\(|\mcurl\s*\()';

  if v_sospechosas is not null then
    raise exception
      'FALLO C19: estas funciones parecen salir a la red: %. La '
      'autenticacion no puede depender de la EC2.', v_sospechosas;
  end if;

  raise notice 'OK   C19 ninguna funcion sale a la red: no depende de la EC2';
end;
$$;

-- -----------------------------------------------------------------------------
-- Caso 20: anon NO puede ejecutar ninguna de las 5 funciones publicas.
--
-- Es el agujero que cierra la migracion 08: el revoke contra PUBLIC no quita
-- el grant directo que Supabase da a anon por ALTER DEFAULT PRIVILEGES.
-- Se comprueba por catalogo y ejecutando de verdad como anon.
-- -----------------------------------------------------------------------------
do $$
declare
  v_firma  regprocedure;
  v_firmas regprocedure[] := array[
    'public.usuario_habilitado()'::regprocedure,
    'public.tiene_rol(text)'::regprocedure,
    'public.tiene_permiso(text)'::regprocedure,
    'public.mi_sesion()'::regprocedure,
    'public.registrar_evento(text, text, text, jsonb, text)'::regprocedure];
begin
  foreach v_firma in array v_firmas
  loop
    if has_function_privilege('anon', v_firma, 'execute') then
      raise exception 'FALLO C20: anon tiene EXECUTE sobre %', v_firma;
    end if;
    if not has_function_privilege('authenticated', v_firma, 'execute') then
      raise exception 'FALLO C20: authenticated perdio EXECUTE sobre %', v_firma;
    end if;
    if not has_function_privilege('service_role', v_firma, 'execute') then
      raise exception 'FALLO C20: service_role perdio EXECUTE sobre %', v_firma;
    end if;
  end loop;
end;
$$;

set local role anon;

do $$
begin
  begin
    perform public.tiene_permiso('app.acceder');
    raise exception 'FALLO C20: anon pudo ejecutar tiene_permiso()';
  exception when insufficient_privilege then
    null; -- lo esperado: 42501
  end;
  begin
    perform public.mi_sesion();
    raise exception 'FALLO C20: anon pudo ejecutar mi_sesion()';
  exception when insufficient_privilege then
    null;
  end;
  raise notice 'OK   C20 anon: sin EXECUTE sobre las 5 funciones publicas';
end;
$$;

reset role;

-- -----------------------------------------------------------------------------
-- Caso 23: que ROL puede ejecutar una funcion NUEVA creada por postgres en public.
--
-- Es la red de seguridad de la migracion 09, y afirma la VERDAD sobre cada rol,
-- no solo la parte buena:
--   - anon          NO puede (la 09 lo cierra: ni grant directo ni via PUBLIC).
--   - PUBLIC        NO figura con EXECUTE en la ACL en bruto.
--   - authenticated SI puede. La 09 NO lo cierra: Supabase le concede EXECUTE
--                   sobre lo nuevo de postgres en public con su propia entrada
--                   de pg_default_acl, y "revoke ... from public" no la toca.
--   - service_role  SI puede, por la misma razon.
-- Las dos afirmaciones "SI puede" son deliberadas: si algun dia se cierra el
-- agujero (o Supabase cambia su valor por defecto) este caso falla y obliga a
-- actualizar la migracion 09 y docs/matriz_permisos.md, en vez de dejar que la
-- documentacion diga lo contrario de la base. Una ACL nula cuenta como PUBLIC.
-- Para cada rol se mira has_function_privilege Y se ejecuta de verdad.
-- Corre como el mismo rol que aplico las migraciones (postgres): los privilegios
-- por defecto solo valen para los objetos que crea el rol que los declaro.
-- Todo cae con el ROLLBACK final.
-- -----------------------------------------------------------------------------
do $$
begin
  if current_user <> 'postgres' then
    raise exception 'FALLO C23: se ejecuto como %, y el caso exige postgres, el rol que aplica las migraciones', current_user;
  end if;
  create function public.prueba_defecto_futuro()
    returns integer language sql as 'select 1';
end;
$$;

do $$
declare
  v_firma regprocedure := 'public.prueba_defecto_futuro()'::regprocedure;
  v_public integer;
begin
  if has_function_privilege('anon', v_firma, 'execute') then
    raise exception 'FALLO C23: una funcion nueva en public es ejecutable por anon';
  end if;

  select count(*) into v_public
  from pg_proc p,
       aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
  where p.oid = v_firma
    and a.grantee = 0
    and a.privilege_type = 'EXECUTE';
  if v_public <> 0 then
    raise exception 'FALLO C23: una funcion nueva en public es ejecutable por PUBLIC';
  end if;

  -- La verdad incomoda, fijada: estos dos roles SI la ejecutan.
  if not has_function_privilege('authenticated', v_firma, 'execute') then
    raise exception 'FALLO C23: authenticated ya NO puede ejecutar una funcion nueva; el agujero se cerro: actualiza la migracion 09 y docs/matriz_permisos.md';
  end if;
  if not has_function_privilege('service_role', v_firma, 'execute') then
    raise exception 'FALLO C23: service_role ya NO puede ejecutar una funcion nueva; actualiza la migracion 09 y docs/matriz_permisos.md';
  end if;

  raise notice 'OK   C23 funcion nueva en public: anon NO, PUBLIC NO, authenticated SI, service_role SI (la 09 solo cierra anon)';
end;
$$;

-- anon: ejecutarla de verdad debe dar 42501.
set local role anon;

do $$
begin
  begin
    perform public.prueba_defecto_futuro();
    raise exception 'FALLO C23: anon pudo ejecutar una funcion nueva de public';
  exception when insufficient_privilege then
    null; -- lo esperado: 42501
  end;
end;
$$;

reset role;

-- authenticated: ejecutarla de verdad FUNCIONA (es el agujero que la 09 no cierra).
set local role authenticated;

do $$
begin
  if public.prueba_defecto_futuro() <> 1 then
    raise exception 'FALLO C23: authenticated ejecuto la funcion y no obtuvo 1';
  end if;
exception when insufficient_privilege then
  raise exception 'FALLO C23: authenticated ya NO puede ejecutar una funcion nueva; el agujero se cerro: actualiza la migracion 09 y docs/matriz_permisos.md';
end;
$$;

reset role;

-- service_role: igual.
set local role service_role;

do $$
begin
  if public.prueba_defecto_futuro() <> 1 then
    raise exception 'FALLO C23: service_role ejecuto la funcion y no obtuvo 1';
  end if;
exception when insufficient_privilege then
  raise exception 'FALLO C23: service_role ya NO puede ejecutar una funcion nueva; actualiza la migracion 09 y docs/matriz_permisos.md';
end;
$$;

reset role;

-- -----------------------------------------------------------------------------
do $$
begin
  raise notice '';
  raise notice '  TODAS LAS PRUEBAS PASARON  (24 casos)';
  raise notice '';
end;
$$;

-- Nada de esto queda en la base.
rollback;
