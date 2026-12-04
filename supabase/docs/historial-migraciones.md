# Historial de migraciones registrado por la nube

**PENDIENTE. Este fichero está vacío a propósito.** Nadie ha guardado todavía la
salida de `supabase migration list` contra el proyecto real, así que no consta
qué migraciones tiene registradas la nube ni cómo se aplicaron.

Mientras siga así: **no uses `supabase db push` y no reejecutes
`consolidado.sql`** sobre el proyecto real. Si las migraciones entraron pegando
SQL en el editor, el historial del CLI está vacío y `db push` intentaría
aplicarlas todas otra vez.

## Qué hay que hacer (lo ejecuta Angel; es solo lectura)

```powershell
cd supabase; supabase link --project-ref <referencia del proyecto>
```

```powershell
supabase migration list
```

Pega aquí la salida completa, con la fecha y quién la ejecutó:

| Fecha | Ejecutado por | Salida de `supabase migration list` |
|---|---|---|
| — | — | — |

## Cómo leerla

- Cada migración debe aparecer en las dos columnas (local y remoto). Hoy hay
  nueve en `../migrations/`; la 09 no está aplicada en la nube.
- Si una migración que **sí** está aplicada en la nube sale solo en la columna
  local, el historial remoto está desfasado. Se corrige registrándola, sin
  reaplicar nada: `supabase migration repair --status applied <versión>`.
