-- =============================================================================
-- Aula Remota (AR-77)  |  DESHACER la migracion 09
-- =============================================================================
--
-- Esto NO es una migracion. Esta a proposito fuera de migrations/, para que la
-- CLI no lo aplique nunca por su cuenta. Se pega a mano en el editor SQL del
-- panel de Supabase, y solo si hace falta volver atras.
--
-- Deja la base como estaba justo antes de
-- migrations/20261204130000_cerrar_defecto_y_sesion.sql.
--
-- Por que existe: aplicar la 09 al proyecto real es un cambio en produccion, y
-- un cambio en produccion sin vuelta atras escrita no deberia hacerse. El
-- procedimiento de la 09 esta en ../README.md; el respaldo, en respaldo.md.
--
-- AVISO HONESTO: esto esta escrito y revisado, pero **no se ha ejecutado**. No
-- es una restauracion comprobada. Si llega el momento de usarlo, hazlo con el
-- respaldo ya tomado, no en su lugar.
--
-- Quien lo ejecuta: el rol `postgres`, que es con el que entra el editor SQL
-- del panel. Es el mismo con el que se aplico la 09, y eso importa para el
-- punto 1.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Devolver el EXECUTE por defecto a PUBLIC en las funciones futuras.
--
-- La 09 hizo "alter default privileges revoke execute on functions from
-- public" (global, sin "in schema", porque los privilegios por defecto de un
-- esquema se suman al valor global y no pueden quitarle nada). Esto lo
-- devuelve.
--
-- Ojo con lo que esta linea NO hace: no toca ninguna funcion que ya exista.
-- Las cinco publicas y las once de administracion llevan sus propios
-- revoke/grant de las migraciones 04 y 08, y siguen como estaban. Solo cambia
-- con que permisos NACE la proxima funcion que cree `postgres`.
-- -----------------------------------------------------------------------------
alter default privileges grant execute on functions to public;

-- -----------------------------------------------------------------------------
-- 2. mi_sesion() como estaba antes de la 09.
--
-- Diferencia exacta, y es una sola: la subconsulta de ROLES vuelve a NO exigir
-- p.habilitado. Es decir, una cuenta deshabilitada vuelve a recibir
-- roles = {admin} con permisos = {}, que es la incoherencia del hallazgo
-- SUP-07. Se deshace entera, a conciencia: deshacer a medias seria peor que no
-- deshacer.
--
-- create or replace conserva los grants de la 04 y de la 08 (revoke a anon,
-- grant a authenticated y a service_role): no hay que volver a concederlos. La
-- firma de salida no cambia, asi que la app no nota nada en el contrato.
--
-- Copiado de migrations/20261203190400_funciones_autorizacion.sql.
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
-- 3. El comentario de la tabla de auditoria.
--
-- La 09 solo escribio un comentario, asi que deshacerlo es cosmetico y se
-- puede omitir sin consecuencias. Se deja por si se quiere el estado exacto
-- anterior. Copiado de migrations/20261203190300_auditoria.sql.
-- -----------------------------------------------------------------------------
comment on table public.auditoria is
  'Registro de acciones. Solo insercion: ni los clientes ni service_role '
  'pueden modificar ni borrar filas.';

-- =============================================================================
-- COMPROBAR QUE EL DESHECHO FUNCIONO
--
-- Las dos consultas de abajo son de solo lectura. Pegalas despues.
--
--   1. El privilegio por defecto vuelve a conceder EXECUTE a PUBLIC:
--        select defaclacl from pg_default_acl
--        where defaclobjtype = 'f' and defaclnamespace = 0;
--      Debe aparecer "=X/postgres" (la concesion a PUBLIC se escribe sin
--      nombre de rol delante del "=").
--
--   2. mi_sesion() vuelve a no filtrar los roles por habilitado:
--        select prosrc from pg_proc
--        where proname = 'mi_sesion'
--          and pronamespace = 'public'::regnamespace;
--      En la subconsulta de roles NO debe aparecer "and p.habilitado".
-- =============================================================================
