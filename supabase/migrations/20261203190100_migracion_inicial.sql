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
