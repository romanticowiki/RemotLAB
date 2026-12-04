-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1 - SQL CONSOLIDADO
-- =============================================================================
--
-- GENERADO AUTOMATICAMENTE. No editar a mano.
-- Fuente: supabase/migrations/. Regenerar con:
--   .\scripts\generar-consolidado.ps1
--
-- Para que sirve: pegarlo entero en el editor SQL del panel de Supabase
-- (SQL Editor > New query) y ejecutarlo de una vez, sin instalar el CLI.
--
-- Va dentro de una transaccion: si algo falla, no queda nada a medias.
--
-- Es idempotente: se puede volver a ejecutar sin duplicar filas ni romper
-- objetos que ya existan.
--
-- !! NO LO REEJECUTES SOBRE EL PROYECTO EN USO !!
-- Idempotente no quiere decir inocuo. La migracion 07 vuelve a conceder al rol
-- admin cualquier permiso que se le haya revocado a mano (por ejemplo
-- infraestructura.apagar antes de una demostracion). El proyecto real ya tiene
-- aplicado todo esto: ver supabase/README.md, seccion "Estado real". Para un
-- cambio nuevo se aplica solo la migracion nueva, no este fichero.
-- Este consolidado sirve para una base vacia o local.
--
-- Lo que esto NO hace: crear usuarios. Despues de ejecutarlo hay que seguir
-- docs/primer_administrador.md.
-- =============================================================================

begin;


-- #############################################################################
-- ## 20261203190100_migracion_inicial.sql
-- #############################################################################

-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1: identidad del administrador
-- 01 - Migracion inicial: esquema privilegiado y utilidades comunes
-- =============================================================================
--
-- Alcance de esta fase: SOLO la base de datos de identidad y permisos de la
-- app movil. No toca Flutter, ni la API de la EC2, ni Lambda, ni Guacamole.
--
-- Los ficheros SQL van sin acentos a proposito: se pegan en el editor SQL de
-- Supabase y pasan por portapapeles, donde el UTF-8 se rompe con facilidad.
-- La documentacion en docs/ si lleva acentos.
--
-- Requiere un proyecto de Supabase: usa auth.uid(), auth.jwt() y los roles
-- anon / authenticated / service_role. No funciona en un PostgreSQL pelado.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Esquema "administracion": procedimientos privilegiados.
--
-- Por que un esquema aparte y no "public": todo lo que vive en public queda
-- expuesto por la API de Supabase (PostgREST). Lo que esta aqui no se expone
-- nunca, por muy mal que se configuren los permisos de una tabla.
-- -----------------------------------------------------------------------------
create schema if not exists administracion;

comment on schema administracion is
  'Procedimientos privilegiados (asignar rol, habilitar cuenta). No se expone '
  'por la API: solo se ejecuta desde el editor SQL o una conexion directa.';

-- PostgREST no expone este esquema, pero ademas le quitamos el permiso de uso
-- a los tres roles de la API. Si alguien lo anade por error a la lista de
-- esquemas expuestos, las funciones siguen sin poder ejecutarse.
revoke all on schema administracion from public;
revoke all on schema administracion from anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- Utilidad: mantener "actualizado_en" sin que nadie tenga que acordarse.
-- -----------------------------------------------------------------------------
create or replace function public.tocar_actualizado_en()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.actualizado_en := now();
  return new;
end;
$$;

comment on function public.tocar_actualizado_en() is
  'Trigger BEFORE UPDATE: pone actualizado_en = now().';

-- Nadie la llama a mano. PostgreSQL comprueba el permiso EXECUTE al CREATE
-- TRIGGER, no cada vez que el trigger salta, asi que quitarlo no lo rompe.
revoke all on function public.tocar_actualizado_en() from public;
revoke all on function public.tocar_actualizado_en() from anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- Nota sobre gen_random_uuid(): viene en el nucleo de PostgreSQL 13+, no hace
-- falta activar pgcrypto.
-- -----------------------------------------------------------------------------


-- #############################################################################
-- ## 20261203190200_perfiles_y_rbac.sql
-- #############################################################################

-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 02 - Perfiles y RBAC: perfiles, roles, permisos y sus relaciones
-- =============================================================================
--
-- Cadena de autorizacion que implementan estas tablas:
--
--   usuario autenticado (auth.users)
--     -> perfil existente y habilitado        (perfiles.habilitado)
--       -> rol asignado                       (usuarios_roles)
--         -> rol habilitado                   (roles.habilitado)
--           -> permiso asociado al rol        (roles_permisos)
--             -> permiso habilitado           (permisos.habilitado)
--               -> operacion autorizada
--
-- Las contrasenas NO estan aqui. Viven en auth.users, que administra Supabase
-- Auth. Esta migracion no las copia, ni las hashea, ni las toca.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- perfiles: lo que la app necesita saber de un usuario autenticado.
--
-- habilitado arranca en FALSE a proposito. Crear una identidad en Supabase
-- Auth no da acceso a nada: hace falta que alguien habilite la cuenta y le
-- asigne un rol desde el esquema administracion.
-- -----------------------------------------------------------------------------
create table if not exists public.perfiles (
  id              uuid primary key references auth.users (id) on delete cascade,
  nombre_completo text,
  habilitado      boolean     not null default false,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),

  constraint perfiles_nombre_no_vacio
    check (nombre_completo is null or btrim(nombre_completo) <> '')
);

comment on table public.perfiles is
  'Datos de aplicacion de un usuario autenticado. La identidad y la '
  'contrasena viven en auth.users; aqui solo esta lo que Supabase Auth no '
  'sabe. Un perfil nuevo nace deshabilitado y sin rol.';
comment on column public.perfiles.id is
  'Mismo UUID que auth.users.id. Si se borra la identidad, se borra el perfil.';
comment on column public.perfiles.habilitado is
  'Interruptor de acceso. En false, las funciones de autorizacion niegan todo '
  'aunque el JWT siga siendo valido. Es el corte inmediato de acceso.';

drop trigger if exists perfiles_tocar_actualizado_en on public.perfiles;
create trigger perfiles_tocar_actualizado_en
  before update on public.perfiles
  for each row execute function public.tocar_actualizado_en();

-- -----------------------------------------------------------------------------
-- roles: perfiles de autorizacion. En esta fase solo existe "admin".
-- -----------------------------------------------------------------------------
create table if not exists public.roles (
  id          uuid primary key default gen_random_uuid(),
  clave       text not null unique,
  nombre      text not null,
  descripcion text,
  habilitado  boolean     not null default true,
  creado_en   timestamptz not null default now(),

  constraint roles_clave_formato check (clave ~ '^[a-z][a-z0-9_]{1,30}$'),
  constraint roles_nombre_no_vacio check (btrim(nombre) <> '')
);

comment on table public.roles is
  'Catalogo de roles. Anadir un rol nuevo es un INSERT, no un cambio de '
  'esquema.';
comment on column public.roles.clave is
  'Identificador logico que usa el codigo (admin). Minusculas y guion bajo.';
comment on column public.roles.habilitado is
  'En false, todos los usuarios con ese rol pierden sus permisos de golpe. '
  'Freno de emergencia para un rol entero.';

-- -----------------------------------------------------------------------------
-- permisos: catalogo de operaciones autorizables.
--
-- Clave con forma "dominio.accion". La restriccion lo obliga, para que no
-- aparezcan claves inventadas con otro estilo dentro de medio ano.
-- -----------------------------------------------------------------------------
create table if not exists public.permisos (
  id          uuid primary key default gen_random_uuid(),
  clave       text not null unique,
  nombre      text not null,
  descripcion text,
  habilitado  boolean     not null default true,
  creado_en   timestamptz not null default now(),

  constraint permisos_clave_formato
    check (clave ~ '^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$'),
  constraint permisos_nombre_no_vacio check (btrim(nombre) <> '')
);

comment on table public.permisos is
  'Catalogo de operaciones autorizables, con forma dominio.accion. Que un '
  'permiso exista aqui NO significa que la operacion este implementada ni '
  'autorizada en AWS.';
comment on column public.permisos.habilitado is
  'En false, el permiso se niega a todo el mundo sin tocar los roles. Sirve '
  'para apagar una operacion concreta durante una demostracion o un incidente.';

-- -----------------------------------------------------------------------------
-- usuarios_roles: quien tiene que rol.
--
-- La restriccion de autoasignacion cumple el requisito "nadie se asigna un rol
-- a si mismo" en la propia tabla, no solo en las politicas. Una restriccion
-- declarativa de una linea hace el trabajo de un trigger de quince.
--
-- Lo que NO evita: que dos administradores se asignen el rol el uno al otro.
-- Eso no lo puede impedir ninguna base de datos; lo detecta la auditoria.
-- -----------------------------------------------------------------------------
create table if not exists public.usuarios_roles (
  usuario_id   uuid not null references public.perfiles (id) on delete cascade,
  rol_id       uuid not null references public.roles (id)    on delete restrict,
  asignado_en  timestamptz not null default now(),
  asignado_por uuid references public.perfiles (id) on delete set null,

  primary key (usuario_id, rol_id),

  constraint usuarios_roles_sin_autoasignacion
    check (asignado_por is null or asignado_por <> usuario_id)
);

comment on table public.usuarios_roles is
  'Asignacion de roles. La clave primaria compuesta impide duplicados.';
comment on column public.usuarios_roles.asignado_por is
  'Quien asigno el rol, si fue otro usuario de la app. NULL cuando lo hizo un '
  'operador desde el editor SQL, que no tiene identidad de aplicacion.';

-- La clave primaria ya indexa (usuario_id, rol_id), que es la busqueda de cada
-- comprobacion de permiso. Estos dos indices son para el otro sentido:
--   rol_id       -> "quien tiene el rol admin" y el ON DELETE RESTRICT de roles
--   asignado_por -> el ON DELETE SET NULL cuando se borra un perfil
-- Sin ellos, PostgreSQL recorre la tabla entera en cada borrado.
create index if not exists usuarios_roles_rol_id_idx
  on public.usuarios_roles (rol_id);
create index if not exists usuarios_roles_asignado_por_idx
  on public.usuarios_roles (asignado_por);

-- -----------------------------------------------------------------------------
-- roles_permisos: que puede hacer cada rol.
--
-- Esta es la razon de no usar una columna booleana por permiso: un permiso
-- nuevo es un INSERT en permisos mas un INSERT aqui. Cero migraciones de
-- esquema, cero despliegues de la app.
-- -----------------------------------------------------------------------------
create table if not exists public.roles_permisos (
  rol_id     uuid not null references public.roles (id)    on delete cascade,
  permiso_id uuid not null references public.permisos (id) on delete cascade,
  creado_en  timestamptz not null default now(),

  primary key (rol_id, permiso_id)
);

comment on table public.roles_permisos is
  'Matriz rol x permiso. Clave primaria compuesta: no hay duplicados posibles.';

create index if not exists roles_permisos_permiso_id_idx
  on public.roles_permisos (permiso_id);

-- -----------------------------------------------------------------------------
-- Alta automatica de perfil al crear una identidad.
--
-- El trigger crea el perfil SIN privilegios: habilitado = false y sin rol.
-- Es deliberado: si alguien consigue registrarse, no obtiene nada.
--
-- Riesgo asumido: si esta funcion falla, el alta de usuario en Supabase Auth
-- falla con ella. Por eso no hace nada que pueda petar (ON CONFLICT DO NOTHING
-- y ningun acceso a tablas de la app aparte de perfiles).
-- -----------------------------------------------------------------------------
create or replace function public.crear_perfil_nuevo_usuario()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.perfiles (id, nombre_completo, habilitado)
  values (
    new.id,
    nullif(btrim(coalesce(new.raw_user_meta_data ->> 'nombre_completo', '')), ''),
    false
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

comment on function public.crear_perfil_nuevo_usuario() is
  'Crea el perfil al insertar una identidad en auth.users. Siempre sin '
  'privilegios: habilitado = false y sin rol asignado.';

revoke all on function public.crear_perfil_nuevo_usuario() from public;
revoke all on function public.crear_perfil_nuevo_usuario()
  from anon, authenticated, service_role;

drop trigger if exists al_crear_usuario_crear_perfil on auth.users;
create trigger al_crear_usuario_crear_perfil
  after insert on auth.users
  for each row execute function public.crear_perfil_nuevo_usuario();

-- -----------------------------------------------------------------------------
-- Row Level Security: se activa AQUI, en la misma migracion que crea las
-- tablas, no mas tarde en la de politicas.
--
-- Si se activara despues, entre una migracion y la otra habria una ventana en
-- la que las tablas estan creadas y expuestas sin ninguna politica. Activarla
-- ya, sin politicas, significa "nadie ve nada" desde el primer segundo.
-- -----------------------------------------------------------------------------
alter table public.perfiles        enable row level security;
alter table public.roles           enable row level security;
alter table public.permisos        enable row level security;
alter table public.usuarios_roles  enable row level security;
alter table public.roles_permisos  enable row level security;

-- -----------------------------------------------------------------------------
-- Privilegios SQL. RLS no sustituye a esto: son dos capas distintas.
--
-- Supabase concede por defecto permisos amplios a anon y authenticated sobre
-- todo lo que se crea en public (ALTER DEFAULT PRIVILEGES). Hay que quitarlos
-- a mano o las tablas quedan al alcance de la API, con RLS como unica defensa.
--
-- Resultado buscado:
--   perfiles        -> SELECT para authenticated, filtrado por RLS
--   el resto        -> nada: los catalogos se leen solo desde las funciones
--                      de autorizacion, que son SECURITY DEFINER
--
-- A service_role no se le quita nada aqui: es la clave secreta del servidor,
-- que de todas formas se salta RLS. Su proteccion es no salir nunca del
-- backend. La excepcion es auditoria (migracion 03).
-- -----------------------------------------------------------------------------
revoke all on table
  public.perfiles, public.roles, public.permisos,
  public.usuarios_roles, public.roles_permisos
  from anon, authenticated;

grant select on table public.perfiles to authenticated;


-- #############################################################################
-- ## 20261203190300_auditoria.sql
-- #############################################################################

-- =============================================================================
-- Aula Remota (AR-77)  |  Supabase fase 1
-- 03 - Auditoria: registro de solo insercion
-- =============================================================================
--
-- Lo que esta tabla arregla de lo que ya tenemos:
--
-- La API de la EC2 escribe hoy un fichero JSONL donde el campo "quien" lo
-- declara el propio cliente. Si el cliente miente, la auditoria miente. Aqui
-- actor_id no lo pone nadie desde fuera: lo pone auth.uid() dentro de
-- registrar_evento() (migracion 04), que lee el JWT firmado por Supabase.
-- =============================================================================

create table if not exists public.auditoria (
  id           uuid primary key default gen_random_uuid(),
  actor_id     uuid references public.perfiles (id) on delete set null,
  actor_correo text,
  accion       text not null,
  recurso      text,
  resultado    text not null default 'ok',
  detalles     jsonb not null default '{}'::jsonb,
  solicitud_id text,
  creado_en    timestamptz not null default now(),

  constraint auditoria_accion_no_vacia check (btrim(accion) <> ''),
  constraint auditoria_resultado_valido
    check (resultado in ('ok', 'denegado', 'error')),
  constraint auditoria_detalles_es_objeto
    check (jsonb_typeof(detalles) = 'object')
);

comment on table public.auditoria is
  'Eventos administrativos. Solo insercion: ni los clientes ni service_role '
  'pueden modificar ni borrar filas.';
comment on column public.auditoria.actor_id is
  'Quien lo hizo, tomado de auth.uid() dentro de registrar_evento(). NULL '
  'cuando la operacion la ejecuto un operador desde el editor SQL, que no '
  'tiene identidad de aplicacion.';
comment on column public.auditoria.actor_correo is
  'Copia del correo que venia en el JWT, tomada en el momento del evento. '
  'Esta duplicado a proposito: si se borra la cuenta, actor_id se queda en '
  'NULL y la fila perderia a quien la causo. Un registro que no se puede '
  'atribuir no sirve de nada.';
comment on column public.auditoria.detalles is
  'Contexto no sensible en JSON. Nunca contrasenas, tokens ni claves.';
comment on column public.auditoria.solicitud_id is
  'Identificador para correlacionar este evento con los registros de la API '
  'de la EC2 o de Lambda cuando se integren.';

-- Consultas previstas: "los ultimos N eventos" y "los ultimos N de este
-- usuario". Un indice para cada una.
create index if not exists auditoria_creado_en_idx
  on public.auditoria (creado_en desc);
create index if not exists auditoria_actor_id_idx
  on public.auditoria (actor_id, creado_en desc);

alter table public.auditoria enable row level security;

-- -----------------------------------------------------------------------------
-- Privilegios: aqui esta el unico sitio donde le quitamos algo a service_role.
--
-- service_role se salta RLS (tiene BYPASSRLS), pero NO se salta los permisos
-- de tabla. Quitarle UPDATE, DELETE y TRUNCATE convierte "solo insercion" en
-- una garantia real, no en una politica que la clave secreta puede ignorar.
--
-- Limite honesto: el dueno de la tabla (postgres, el editor SQL del panel)
-- sigue pudiendo modificarla. Contra el dueno de la base de datos no protege
-- ningun permiso. Si eso llega a importar, el sitio del registro es otro
-- sistema, no esta base.
-- -----------------------------------------------------------------------------
revoke all on table public.auditoria from anon, authenticated;
grant select on table public.auditoria to authenticated;  -- lo filtra RLS

revoke update, delete, truncate on table public.auditoria from service_role;

-- Los clientes no tienen INSERT. La unica via de escritura es
-- registrar_evento(), que sella la identidad. Un cliente no puede inventarse
-- un actor porque no puede escribir en la tabla.


-- #############################################################################
-- ## 20261203190400_funciones_autorizacion.sql
-- #############################################################################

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


-- #############################################################################
-- ## 20261203190500_politicas_rls.sql
-- #############################################################################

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


-- #############################################################################
-- ## 20261203190600_procedimientos_administracion.sql
-- #############################################################################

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


-- #############################################################################
-- ## 20261203190700_datos_iniciales.sql
-- #############################################################################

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


-- #############################################################################
-- ## 20261204120000_permisos_api.sql
-- #############################################################################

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


-- #############################################################################
-- ## 20261204130000_cerrar_defecto_y_sesion.sql
-- #############################################################################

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


commit;

