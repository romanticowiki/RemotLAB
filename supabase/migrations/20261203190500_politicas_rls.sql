-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 05 - Politicas de Row Level Security
-- =============================================================================
--
-- RLS ya quedo activada en las migraciones 02 y 03. Aqui van las politicas.
--
-- Negacion por defecto: una tabla con RLS activada y SIN politicas no
-- devuelve ni una fila y no acepta ni una escritura. Ese es el estado
-- deliberado de roles, permisos, usuarios_roles y roles_permisos. No llevan
-- politica porque nadie las lee por la API: se leen desde las funciones de
-- autorizacion, que son SECURITY DEFINER.
--
-- Las funciones se llaman envueltas en (select ...) a proposito. Asi
-- PostgreSQL las evalua una vez por consulta en vez de una vez por fila.
-- Con siete cuentas da igual; con mil no.
--
-- Resumen de lo que queda permitido:
--
--   tabla            anon   authenticated                       service_role
--   ---------------   ----   ---------------------------------   ------------
--   perfiles         nada   SELECT de su fila, o todas si admin   todo
--   roles            nada   nada                                  todo
--   permisos         nada   nada                                  todo
--   usuarios_roles   nada   nada                                  todo
--   roles_permisos   nada   nada                                  todo
--   auditoria        nada   SELECT con permiso auditoria.consultar  INSERT y SELECT
--
-- "nada" es literal: ni permiso de tabla, ni politica.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- perfiles
--
-- Dos politicas de SELECT. Varias politicas del mismo comando se suman con
-- OR, asi que un admin ve todas las filas y cualquier otro ve solo la suya.
--
-- Hoy las dos coinciden, porque todas las cuentas son admin. La de "su fila"
-- esta para cuando exista un rol que no sea admin: ese dia no hay que tocar
-- nada.
-- -----------------------------------------------------------------------------
drop policy if exists perfiles_select_propio on public.perfiles;
create policy perfiles_select_propio
  on public.perfiles
  for select
  to authenticated
  using (id = auth.uid());

drop policy if exists perfiles_select_admin on public.perfiles;
create policy perfiles_select_admin
  on public.perfiles
  for select
  to authenticated
  using ((select public.tiene_rol('admin')));

-- No hay politica de INSERT, UPDATE ni DELETE sobre perfiles. A proposito:
--
--   * nadie se habilita a si mismo        (habilitado es intocable)
--   * nadie se cambia el nombre           (no hay pantalla que lo pida)
--   * nadie borra un perfil
--
-- Los perfiles los crea el trigger de auth.users y los modifica el esquema
-- administracion.
--
-- Si algun dia hace falta que cada uno edite su nombre, no se hace con una
-- politica de UPDATE a secas: eso dejaria tocar tambien habilitado. Se hace
-- con permiso por columna, que es lo que de verdad lo limita:
--
--   grant update (nombre_completo) on public.perfiles to authenticated;
--   create policy perfiles_update_propio on public.perfiles
--     for update to authenticated
--     using (id = auth.uid()) with check (id = auth.uid());
--
-- Queda escrito aqui y sin ejecutar: hoy no hace falta.

-- -----------------------------------------------------------------------------
-- roles, permisos, usuarios_roles, roles_permisos: sin politicas.
--
-- Esto no es un olvido. Sin politica no hay acceso, y ademas en la migracion
-- 02 se les quitaron los permisos de tabla a anon y authenticated. Dos capas
-- que dicen lo mismo: por la API no se llega.
--
-- Consecuencia buscada: un usuario no puede asignarse un rol, ni concederse
-- un permiso, ni leer quien tiene que. No porque una politica se lo niegue,
-- sino porque no existe ninguna via.
-- -----------------------------------------------------------------------------

-- -----------------------------------------------------------------------------
-- auditoria
--
-- Lectura solo con el permiso auditoria.consultar. Escritura solo por
-- registrar_evento(). Ni UPDATE ni DELETE para nadie.
-- -----------------------------------------------------------------------------
drop policy if exists auditoria_select_con_permiso on public.auditoria;
create policy auditoria_select_con_permiso
  on public.auditoria
  for select
  to authenticated
  using ((select public.tiene_permiso('auditoria.consultar')));

-- Sin politica de INSERT: el cliente no escribe directamente ni aunque
-- tuviera el permiso de tabla, que tampoco tiene.
-- Sin politica de UPDATE ni DELETE: la tabla es de solo insercion.

-- -----------------------------------------------------------------------------
-- Comprobacion rapida de que RLS quedo activada en las seis tablas.
-- Si alguna sale en false, la migracion aborta en vez de dejar un agujero.
-- -----------------------------------------------------------------------------
do $$
declare
  v_sin_rls text;
begin
  select string_agg(c.relname, ', ')
  into v_sin_rls
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relkind = 'r'
    and c.relname in ('perfiles', 'roles', 'permisos',
                      'usuarios_roles', 'roles_permisos', 'auditoria')
    and not c.relrowsecurity;

  if v_sin_rls is not null then
    raise exception 'Estas tablas quedaron sin RLS: %', v_sin_rls;
  end if;
end;
$$;
