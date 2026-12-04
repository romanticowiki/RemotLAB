-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 07 - Datos iniciales: el rol admin y el catalogo de permisos
-- =============================================================================
--
-- Aqui NO hay usuarios, ni correos, ni contrasenas, ni cuentas de ejemplo.
-- Solo el catalogo. El primer administrador se crea a mano siguiendo
-- docs/primer_administrador.md, porque su contrasena no puede salir de un
-- fichero versionado.
--
-- Todo con ON CONFLICT DO NOTHING: esta migracion se puede volver a ejecutar
-- sin romper nada ni duplicar filas.
--
-- OJO con una consecuencia de eso: si en algun momento se revoca un permiso al
-- rol admin (por ejemplo infraestructura.apagar antes de una demostracion) y
-- luego se vuelve a ejecutar esta migracion o el consolidado, el permiso se
-- devuelve. Es lo que hace que la instalacion sea reproducible, pero conviene
-- saberlo antes de reejecutar nada en un sistema en uso.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Roles. En esta fase solo existe uno.
-- -----------------------------------------------------------------------------
insert into public.roles (clave, nombre, descripcion)
values (
  'admin',
  'Administrador',
  'Administracion autorizada de la aplicacion y de la infraestructura de Aula Remota.'
)
on conflict (clave) do nothing;

-- -----------------------------------------------------------------------------
-- Permisos.
--
-- Aviso que importa: que estos permisos existan en la base de datos NO
-- significa que las operaciones esten implementadas ni autorizadas en AWS.
-- infraestructura.apagar, por ejemplo, describe una intencion; quien de
-- verdad decide si la EC2 se apaga es el IAM de la instancia y la API, que en
-- esta fase no consultan esta base para nada.
-- -----------------------------------------------------------------------------
insert into public.permisos (clave, nombre, descripcion)
values
  ('app.acceder',
   'Entrar en la aplicacion',
   'Permiso minimo para usar la app movil. Sin el, la sesion se autentica pero no hay acceso.'),

  ('infraestructura.consultar',
   'Consultar el estado de la infraestructura',
   'Ver si el servidor esta encendido, las sesiones abiertas y las alertas.'),

  ('infraestructura.encender',
   'Encender el servidor',
   'Arrancar la instancia EC2 del laboratorio.'),

  ('infraestructura.apagar',
   'Apagar el servidor',
   'Detener la instancia EC2. Corta las sesiones abiertas.'),

  ('infraestructura.reiniciar',
   'Reiniciar el servidor',
   'Reiniciar la instancia EC2. Corta las sesiones abiertas.'),

  ('auditoria.consultar',
   'Consultar la auditoria',
   'Leer el registro de eventos administrativos.')
on conflict (clave) do nothing;

-- -----------------------------------------------------------------------------
-- El rol admin recibe los seis permisos base (los otros seis llegan en la 08).
--
-- Se hace con un SELECT sobre las claves en vez de con UUID escritos a mano:
-- los UUID los genera la base en cada instalacion y no se pueden saber de
-- antemano.
-- -----------------------------------------------------------------------------
insert into public.roles_permisos (rol_id, permiso_id)
select r.id, pe.id
from public.roles r
cross join public.permisos pe
where r.clave = 'admin'
  and pe.clave in (
    'app.acceder',
    'infraestructura.consultar',
    'infraestructura.encender',
    'infraestructura.apagar',
    'infraestructura.reiniciar',
    'auditoria.consultar'
  )
on conflict (rol_id, permiso_id) do nothing;

-- -----------------------------------------------------------------------------
-- Comprobacion: el rol admin tiene que acabar con el CONJUNTO esperado de
-- permisos, no con un numero.
--
-- Contar (<> 6) se rompia cada vez que se ampliaba el catalogo: la migracion 08
-- lleva el total a 12 y este bloque se ejecuta tambien al reejecutar el
-- consolidado. Por eso se comprueban dos cosas:
--   * faltan: los seis permisos base tienen que estar todos;
--   * sobran: ninguno puede estar fuera del catalogo conocido (los seis base
--     mas los seis de 20261204120000_permisos_api.sql).
-- Asi sigue detectando un permiso que falte o uno de mas. Al ampliar el
-- catalogo otra vez, se anade la clave a v_catalogo.
-- Si no, la migracion aborta en vez de dejar el catalogo a medias.
-- -----------------------------------------------------------------------------
do $$
declare
  v_base     text[] := array[
    'app.acceder', 'infraestructura.consultar', 'infraestructura.encender',
    'infraestructura.apagar', 'infraestructura.reiniciar', 'auditoria.consultar'];
  v_catalogo text[] := array[
    'app.acceder', 'infraestructura.consultar', 'infraestructura.encender',
    'infraestructura.apagar', 'infraestructura.reiniciar', 'auditoria.consultar',
    'escritorios.observar', 'sesiones.expulsar', 'sesiones.readmitir',
    'sesiones.congelar', 'sesiones.descongelar', 'avisos.reconocer'];
  v_tiene    text[];
  v_faltan   text[];
  v_sobran   text[];
begin
  select coalesce(array_agg(pe.clave order by pe.clave), '{}')
  into v_tiene
  from public.roles r
  join public.roles_permisos rp on rp.rol_id = r.id
  join public.permisos pe on pe.id = rp.permiso_id
  where r.clave = 'admin';

  select coalesce(array_agg(c order by c), '{}') into v_faltan
  from unnest(v_base) c where c <> all (v_tiene);

  select coalesce(array_agg(c order by c), '{}') into v_sobran
  from unnest(v_tiene) c where c <> all (v_catalogo);

  if array_length(v_faltan, 1) is not null then
    raise exception 'Al rol admin le faltan permisos: %.', v_faltan;
  end if;
  if array_length(v_sobran, 1) is not null then
    raise exception 'El rol admin tiene permisos fuera del catalogo: %.', v_sobran;
  end if;
end;
$$;
