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
