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
