#Requires -Version 7.0

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('maestro1','alumno1')]
    [string]$Usuario,

    [switch]$IncluirIntentosFallidos
)

$ErrorActionPreference = 'Stop'
$inventario = Join-Path $PSScriptRoot '../ansible/inventory/group_vars/lab/secrets.yml'
$leer = @'
import json
import sys
import yaml

try:
    with open(sys.argv[1], encoding="utf-8") as archivo:
        valor = yaml.safe_load(archivo)["pw_guac"][sys.argv[2]]
    if not isinstance(valor, str) or not valor:
        sys.exit(1)
    print(json.dumps(valor, ensure_ascii=True))
except (KeyError, OSError, TypeError, ValueError, yaml.YAMLError):
    sys.exit(1)
'@

$respuesta = python -c $leer $inventario $Usuario 2>$null
if ($LASTEXITCODE -ne 0 -or -not $respuesta) {
    throw 'No se pudo leer la credencial del inventario. Verifica el archivo local y Python con PyYAML.'
}
$seguro = ConvertTo-SecureString ($respuesta | ConvertFrom-Json) -AsPlainText -Force
$respuesta = $null
$credencial = [pscredential]::new($Usuario, $seguro)
$rol = if ($Usuario -eq 'maestro1') { 'maestro' } else { 'alumno' }
try {
    & (Join-Path $PSScriptRoot '../probar-api.ps1') -Servidor 'https://lab.aulasremotas.net' -Usuario $Usuario -Credencial $credencial -RolEsperado $rol -SinIntentosFallidos:(-not $IncluirIntentosFallidos)
    $codigo = $LASTEXITCODE
} finally {
    $seguro.Dispose()
}
exit $codigo
