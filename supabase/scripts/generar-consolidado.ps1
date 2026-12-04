<#
.SINOPSIS
Junta las migraciones en un unico consolidado.sql para el editor SQL.

.DESCRIPCION
Las migraciones de migrations/ son la fuente de verdad. Este guion las pega en
orden en consolidado.sql, envuelto en una transaccion, para quien prefiera
pegar un solo bloque en el editor SQL del panel de Supabase en vez de instalar
el CLI.

No se edita consolidado.sql a mano: se edita la migracion y se vuelve a
ejecutar esto. Asi no hay dos versiones del mismo SQL que se puedan separar.

.EJEMPLO
  .\scripts\generar-consolidado.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$raiz       = Split-Path -Parent $PSScriptRoot
$migraciones = Join-Path $raiz 'migrations'
$salida     = Join-Path $raiz 'consolidado.sql'

$ficheros = Get-ChildItem -Path $migraciones -Filter '*.sql' | Sort-Object Name
if ($ficheros.Count -eq 0) {
    throw "No hay migraciones en $migraciones"
}

$texto = New-Object System.Text.StringBuilder

$cabecera = @'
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

'@

[void]$texto.AppendLine($cabecera)

foreach ($f in $ficheros) {
    [void]$texto.AppendLine('')
    [void]$texto.AppendLine('-- #############################################################################')
    [void]$texto.AppendLine("-- ## $($f.Name)")
    [void]$texto.AppendLine('-- #############################################################################')
    [void]$texto.AppendLine('')
    [void]$texto.AppendLine((Get-Content -Path $f.FullName -Raw))
}

[void]$texto.AppendLine('')
[void]$texto.AppendLine('commit;')
[void]$texto.AppendLine('')

# Sin BOM: el editor SQL de Supabase se come el primer caracter si lo lleva.
$sinBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($salida, $texto.ToString(), $sinBom)

$lineas = (Get-Content -Path $salida | Measure-Object -Line).Lines
Write-Host "consolidado.sql generado: $($ficheros.Count) migraciones, $lineas lineas" -ForegroundColor Green
foreach ($f in $ficheros) { Write-Host "  + $($f.Name)" }
