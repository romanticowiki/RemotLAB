<#
.SYNOPSIS
    Gestiona las ubicaciones de administracion (admin_cidrs) en terraform.tfvars
    y aplica el cambio al security group del laboratorio.

.DESCRIPTION
    El SSH del laboratorio solo acepta conexiones desde los CIDR listados en
    admin_cidrs. Hay dos problemas que este script resuelve:

      1. El ISP mueve la IP de casa cada pocos dias. Cuando cambia, la regla del
         puerto 22 apunta a un rango que ya no es el nuestro y Ansible se queda
         en timeout sin explicacion.

      2. Se trabaja desde varios sitios (casa, la escuela, la biblioteca).
         Guardar solo la ubicacion actual hace perder el acceso desde las otras.

    admin_cidrs es un mapa { etiqueta = "CIDR" }, asi que las ubicaciones
    conviven. Este script ANADE o ACTUALIZA una entrada y deja las demas
    intactas.

      1. Averigua la IPv4 publica actual (forzando IPv4).
      2. Calcula el bloque CIDR.
      3. Si ya esta guardado, no hace nada.
      4. Si no, lo anade bajo la etiqueta que se le diga, respalda el fichero,
         planifica y pide confirmacion antes de aplicar.

.PARAMETER Nombre
    Etiqueta de la ubicacion: casa, escuela, biblioteca, movil... Si no se
    indica, el script la pregunta.

.PARAMETER Prefijo
    Longitud del prefijo CIDR. 24 por defecto: cubre los cambios de IP dentro
    del mismo bloque sin abrir el puerto 22 a internet. 32 para una sola IP.

.PARAMETER Listar
    Muestra las ubicaciones guardadas y si la IP actual esta entre ellas.
    No modifica nada.

.PARAMETER Quitar
    Elimina la ubicacion con esa etiqueta.

.PARAMETER SoloMostrar
    Informa de la IP y de si hace falta cambiar algo. No edita ni aplica.

.PARAMETER Si
    Aplica sin pedir confirmacion.

.EXAMPLE
    .\scripts\actualizar-ip-admin.ps1 -SoloMostrar
    Dice cual es la IP actual y si ya esta guardada.

.EXAMPLE
    .\scripts\actualizar-ip-admin.ps1 -Listar
    Muestra las ubicaciones registradas.

.EXAMPLE
    .\scripts\actualizar-ip-admin.ps1 -Nombre biblioteca
    Guarda la red donde estas ahora como "biblioteca", conservando las demas.

.EXAMPLE
    .\scripts\actualizar-ip-admin.ps1 -Quitar biblioteca
    Quita esa ubicacion cuando ya no se use.

.NOTES
    Proyecto: Aula Remota (AR-77) - RFD Innovations

    ESTO ES PROVISIONAL. El requerimiento "Refuerzo de seguridad del sistema"
    (05/12/2026) pide migrar el acceso administrativo a AWS Session Manager, que
    elimina el problema de raiz: no hace falta abrir el puerto 22 ni mantener
    ninguna IP. Mientras eso no este, este script evita quedarse fuera.
#>

#Requires -Version 5.1
[CmdletBinding(DefaultParameterSetName = 'Actualizar')]
param(
    [Parameter(ParameterSetName = 'Actualizar')]
    [ValidatePattern('^[A-Za-z0-9_-]+$')]
    [string]$Nombre,

    [Parameter(ParameterSetName = 'Actualizar')]
    [ValidateRange(16, 32)]
    [int]$Prefijo = 24,

    [Parameter(ParameterSetName = 'Actualizar')]
    [switch]$SoloMostrar,

    [Parameter(ParameterSetName = 'Actualizar')]
    [switch]$Si,

    [Parameter(ParameterSetName = 'Listar', Mandatory = $true)]
    [switch]$Listar,

    [Parameter(ParameterSetName = 'Quitar', Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9_-]+$')]
    [string]$Quitar
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$raiz   = Split-Path -Parent $PSScriptRoot
$tfvars = Join-Path $raiz 'terraform.tfvars'

function Write-Paso  { param([string]$m) Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Bien  { param([string]$m) Write-Host "    $m" -ForegroundColor Green }
function Write-Aviso { param([string]$m) Write-Host "    $m" -ForegroundColor Yellow }

# El patron captura el bloque completo:  1 = "admin_cidrs = {",  2 = interior,
# 3 = la llave de cierre con su sangria.
$patronBloque = '(?ms)^([ \t]*admin_cidrs[ \t]*=[ \t]*\{)(.*?)^([ \t]*\})[ \t]*$'

# ---------------------------------------------------------------------------
# Lectura y escritura del bloque admin_cidrs
# ---------------------------------------------------------------------------
function Get-Bloque {
    if (-not (Test-Path -LiteralPath $tfvars)) {
        throw "No encuentro terraform.tfvars en '$raiz'. Ejecuta el script desde aulaRemota\scripts\."
    }
    $contenido = Get-Content -LiteralPath $tfvars -Raw
    $m = [regex]::Match($contenido, $patronBloque)
    if (-not $m.Success) {
        throw @"
No encuentro un bloque 'admin_cidrs = { ... }' en terraform.tfvars.

Si todavia tiene la linea antigua 'admin_cidr = "..."' (en singular), cambiala a
mano por el formato nuevo y vuelve a lanzar el script:

admin_cidrs = {
  casa = "203.0.113.0/24"
}
"@
    }

    # Un IDictionary ordenado para que el fichero no se reordene en cada
    # ejecucion y los diffs sigan siendo legibles.
    $entradas  = New-Object System.Collections.Specialized.OrderedDictionary
    $comentarios = New-Object System.Collections.Generic.List[string]

    foreach ($linea in ($m.Groups[2].Value -split "`r?`n")) {
        if ($linea.Trim() -eq '') { continue }
        if ($linea.Trim().StartsWith('#')) { $comentarios.Add($linea.Trim()); continue }
        $e = [regex]::Match($linea, '^\s*([A-Za-z0-9_-]+)\s*=\s*"([^"]+)"\s*,?\s*$')
        if ($e.Success) {
            $entradas[$e.Groups[1].Value] = $e.Groups[2].Value
        }
        else {
            throw "No entiendo esta linea dentro de admin_cidrs: '$linea'. Revisa terraform.tfvars a mano."
        }
    }

    return [pscustomobject]@{
        Contenido   = $contenido
        Entradas    = $entradas
        Comentarios = $comentarios
        Apertura    = $m.Groups[1].Value
        Cierre      = $m.Groups[3].Value
    }
}

function Set-Bloque {
    param(
        [Parameter(Mandatory)] $Bloque,
        [Parameter(Mandatory)] $Entradas
    )

    # Alinear los '=' para que el fichero quede legible.
    $ancho = 0
    foreach ($k in $Entradas.Keys) { if ($k.Length -gt $ancho) { $ancho = $k.Length } }

    $lineas = New-Object System.Collections.Generic.List[string]
    foreach ($c in $Bloque.Comentarios) { $lineas.Add("  $c") }
    foreach ($k in $Entradas.Keys) {
        $lineas.Add(('  {0} = "{1}"' -f $k.PadRight($ancho), $Entradas[$k]))
    }

    $interior = "`n" + ($lineas -join "`n") + "`n"
    $nuevo    = [regex]::Replace(
        $Bloque.Contenido, $patronBloque,
        { param($m) $m.Groups[1].Value + $interior + $m.Groups[3].Value }
    )

    # UTF-8 SIN BOM: Set-Content -Encoding utf8 en PowerShell 5.1 escribe BOM y
    # un BOM al principio de un .tfvars puede romper el parser de HCL.
    [System.IO.File]::WriteAllText($tfvars, $nuevo, (New-Object System.Text.UTF8Encoding $false))
}

function Show-Entradas {
    param($Entradas, [string]$Resaltar)
    foreach ($k in $Entradas.Keys) {
        $marca = if ($Resaltar -and $Entradas[$k] -eq $Resaltar) { ' <- estas aqui' } else { '' }
        Write-Host ("    {0,-14} {1}{2}" -f $k, $Entradas[$k], $marca) -ForegroundColor $(if ($marca) { 'Green' } else { 'Gray' })
    }
}

# ---------------------------------------------------------------------------
# Deteccion de la IPv4 publica
# ---------------------------------------------------------------------------
function Test-EsIPv4 {
    param([string]$Texto)
    $direccion = [System.Net.IPAddress]::Any
    if (-not [System.Net.IPAddress]::TryParse($Texto, [ref]$direccion)) { return $false }
    return ($direccion.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork)
}

function Get-IPv4Publica {
    # ENDPOINTS SOLO IPv4, A PROPOSITO.
    #
    # La conexion de casa tiene IPv6 activo. Los servicios de doble pila
    # (ifconfig.me, checkip.amazonaws.com) responden por IPv6 cuando el sistema
    # lo prefiere y devuelven la direccion v6, que no sirve: la regla del puerto
    # 22 es IPv4 y espera un CIDR v4.
    #
    # Estos hostnames solo tienen registro A, asi que la peticion sale
    # forzosamente por IPv4.
    $servicios = @(
        'https://ipv4.icanhazip.com',
        'https://v4.ident.me',
        'https://api-ipv4.ipify.org'
    )

    foreach ($url in $servicios) {
        try {
            $r = (Invoke-RestMethod -Uri $url -TimeoutSec 10 | Out-String).Trim()
            if (Test-EsIPv4 $r) {
                Write-Bien "$r  (segun $(([uri]$url).Host))"
                return $r
            }
            Write-Aviso "$(([uri]$url).Host) devolvio algo que no es IPv4: '$r'"
        }
        catch {
            Write-Aviso "$(([uri]$url).Host) no respondio: $($_.Exception.Message)"
        }
    }

    # Ultimo recurso: curl -4 fuerza IPv4 en el socket.
    Write-Aviso "Ningun servicio respondio. Probando con curl -4."
    try {
        $r = (& curl.exe -4 -s --max-time 10 https://ifconfig.me/ip | Out-String).Trim()
        if (Test-EsIPv4 $r) {
            Write-Bien "$r  (segun curl -4)"
            return $r
        }
    }
    catch {
        Write-Aviso "curl tampoco: $($_.Exception.Message)"
    }

    throw "No pude averiguar la IPv4 publica. Averiguala a mano (curl -4 ifconfig.me) y edita admin_cidrs en terraform.tfvars."
}

function Get-Cidr {
    param([string]$Ip, [int]$Bits)
    $partes = $Ip.Split('.') | ForEach-Object { [int]$_ }
    $entero = ([uint32]$partes[0] -shl 24) -bor ([uint32]$partes[1] -shl 16) -bor `
              ([uint32]$partes[2] -shl 8)  -bor  [uint32]$partes[3]

    # Mascara bit a bit. Se construye con un bucle en lugar de un desplazamiento
    # sobre 0xFFFFFFFF porque en PowerShell 5.1 el tipo del literal hexadecimal
    # no es predecible y un -shl sobre [int] desborda al signo.
    $mascara = [uint32]0
    for ($i = 0; $i -lt $Bits; $i++) { $mascara = $mascara -bor ([uint32]1 -shl (31 - $i)) }
    $red = $entero -band $mascara

    return '{0}.{1}.{2}.{3}/{4}' -f `
        (($red -shr 24) -band 0xFF), (($red -shr 16) -band 0xFF),
        (($red -shr 8)  -band 0xFF),  ($red -band 0xFF), $Bits
}

# ---------------------------------------------------------------------------
# Aplicar con Terraform
# ---------------------------------------------------------------------------
function Invoke-Aplicar {
    param([string]$Respaldo, [string]$Resumen)

    if (-not (Get-Command terraform -ErrorAction SilentlyContinue)) {
        Write-Aviso "terraform no esta en el PATH. El fichero quedo actualizado, pero hay que aplicarlo a mano:"
        Write-Host  "      cd `"$raiz`"; terraform apply" -ForegroundColor Gray
        return
    }

    Write-Paso "Planificando el cambio"
    Push-Location $raiz
    try {
        $plan = Join-Path $env:TEMP "plan-ip-$(Get-Date -Format 'yyyyMMddHHmmss').bin"
        terraform plan -out="$plan" | Write-Host
        if ($LASTEXITCODE -ne 0) {
            Write-Aviso "terraform plan fallo. Restaurando el respaldo."
            Copy-Item -LiteralPath $Respaldo -Destination $tfvars -Force
            throw "terraform plan devolvio $LASTEXITCODE. No se aplico nada y tfvars quedo como estaba."
        }

        # Una regla de security group no tiene estado: cambiarla no debe tocar la
        # instancia ni el disco. Si el plan los toca, algo mas se movio.
        $texto = terraform show -no-color $plan 2>&1 | Out-String
        if ($texto -match '(?m)^\s*[-~+/]+\s+resource\s+"aws_(instance|ebs_volume)"') {
            Write-Aviso "El plan toca aws_instance o aws_ebs_volume. Eso NO deberia pasar al cambiar una IP."
            Write-Aviso "Restaurando el respaldo y parando. Revisalo a mano."
            Copy-Item -LiteralPath $Respaldo -Destination $tfvars -Force
            Remove-Item -LiteralPath $plan -ErrorAction SilentlyContinue
            throw "Plan rechazado por seguridad."
        }

        if (-not $Si) {
            Write-Host ""
            if ((Read-Host "Aplicar este cambio? (s/N)") -notmatch '^[sSyY]') {
                Write-Aviso "Cancelado. Restaurando el respaldo."
                Copy-Item -LiteralPath $Respaldo -Destination $tfvars -Force
                Remove-Item -LiteralPath $plan -ErrorAction SilentlyContinue
                return
            }
        }

        Write-Paso "Aplicando"
        terraform apply "$plan" | Write-Host
        if ($LASTEXITCODE -ne 0) {
            throw "terraform apply devolvio $LASTEXITCODE. El security group puede haber quedado a medias: revisalo."
        }
        Remove-Item -LiteralPath $plan -ErrorAction SilentlyContinue

        Write-Paso "Listo"
        Write-Bien $Resumen
        Write-Host ""
        Write-Host "    Comprueba el acceso:" -ForegroundColor Gray
        Write-Host "      cd ansible; ansible lab -m ping" -ForegroundColor Gray
    }
    finally {
        Pop-Location
    }
}

# ===========================================================================
# MODO -Listar
# ===========================================================================
if ($PSCmdlet.ParameterSetName -eq 'Listar') {
    $bloque = Get-Bloque
    Write-Paso "Averiguando la IP publica"
    $ip   = Get-IPv4Publica
    $aqui = @($bloque.Entradas.Keys | Where-Object { $ip -and (Get-Cidr $ip ([int]($bloque.Entradas[$_] -split '/')[1])) -eq $bloque.Entradas[$_] })

    Write-Paso "Ubicaciones guardadas ($($bloque.Entradas.Count))"
    Show-Entradas -Entradas $bloque.Entradas -Resaltar $(if ($aqui.Count) { $bloque.Entradas[$aqui[0]] } else { $null })

    Write-Host ""
    if ($aqui.Count) {
        Write-Bien "La IP actual ya esta cubierta por '$($aqui[0])'. No hay nada que hacer."
    }
    else {
        Write-Aviso "La IP actual ($ip) NO esta en la lista. Guardala con:"
        Write-Host  "      .\scripts\actualizar-ip-admin.ps1 -Nombre <etiqueta>" -ForegroundColor Gray
    }
    exit 0
}

# ===========================================================================
# MODO -Quitar
# ===========================================================================
if ($PSCmdlet.ParameterSetName -eq 'Quitar') {
    $bloque = Get-Bloque

    if (-not $bloque.Entradas.Contains($Quitar)) {
        Write-Aviso "No hay ninguna ubicacion llamada '$Quitar'. Las que hay:"
        Show-Entradas -Entradas $bloque.Entradas
        exit 1
    }
    if ($bloque.Entradas.Count -le 1) {
        throw "'$Quitar' es la unica ubicacion. Quitarla dejaria el SSH sin ningun origen permitido y perderias el acceso a la instancia."
    }

    $cidr = $bloque.Entradas[$Quitar]
    Write-Paso "Quitando la ubicacion '$Quitar' ($cidr)"

    $respaldo = "$tfvars.respaldo-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $tfvars -Destination $respaldo
    Write-Bien "Respaldo: $(Split-Path -Leaf $respaldo)"

    $nuevas = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($k in $bloque.Entradas.Keys) { if ($k -ne $Quitar) { $nuevas[$k] = $bloque.Entradas[$k] } }
    Set-Bloque -Bloque $bloque -Entradas $nuevas

    Write-Bien "Quedan $($nuevas.Count):"
    Show-Entradas -Entradas $nuevas

    Invoke-Aplicar -Respaldo $respaldo -Resumen "La ubicacion '$Quitar' ya no tiene acceso por SSH."
    exit 0
}

# ===========================================================================
# MODO normal: anadir o actualizar la ubicacion actual
# ===========================================================================
$bloque = Get-Bloque

Write-Paso "Averiguando la IP publica"
$ip        = Get-IPv4Publica
$cidrNuevo = Get-Cidr $ip $Prefijo
Write-Bien "Bloque calculado: $cidrNuevo"

Write-Paso "Comparando con terraform.tfvars"
Write-Host "    ubicaciones guardadas: $($bloque.Entradas.Count)"
Show-Entradas -Entradas $bloque.Entradas -Resaltar $cidrNuevo

# Caso 1: el CIDR ya esta guardado con alguna etiqueta.
$yaEsta = @($bloque.Entradas.Keys | Where-Object { $bloque.Entradas[$_] -eq $cidrNuevo })
if ($yaEsta.Count) {
    Write-Host ""
    Write-Bien "Esta red ya esta guardada como '$($yaEsta[0])'. No hay nada que cambiar."
    exit 0
}

Write-Host ""
Write-Aviso "La red actual ($cidrNuevo) no esta guardada."

if ($SoloMostrar) {
    Write-Aviso "Para guardarla:  .\scripts\actualizar-ip-admin.ps1 -Nombre <etiqueta>"
    exit 0
}

# Pedir la etiqueta si no se dio.
if (-not $Nombre) {
    Write-Host ""
    Write-Host "    Con que nombre la guardo? (casa, escuela, biblioteca, movil...)" -ForegroundColor Gray
    $Nombre = (Read-Host "    Etiqueta").Trim()
    if ($Nombre -notmatch '^[A-Za-z0-9_-]+$') {
        throw "Etiqueta vacia o con caracteres no validos. Usa solo letras, numeros, guion y guion bajo."
    }
}

$sustituye = $bloque.Entradas.Contains($Nombre)
if ($sustituye) {
    Write-Paso "Actualizando '$Nombre': $($bloque.Entradas[$Nombre])  ->  $cidrNuevo"
}
else {
    Write-Paso "Anadiendo '$Nombre' = $cidrNuevo (las demas se conservan)"
}

$respaldo = "$tfvars.respaldo-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
Copy-Item -LiteralPath $tfvars -Destination $respaldo
Write-Bien "Respaldo: $(Split-Path -Leaf $respaldo)"

$nuevas = New-Object System.Collections.Specialized.OrderedDictionary
foreach ($k in $bloque.Entradas.Keys) { $nuevas[$k] = $bloque.Entradas[$k] }
$nuevas[$Nombre] = $cidrNuevo

Set-Bloque -Bloque $bloque -Entradas $nuevas

Write-Bien "admin_cidrs ahora tiene $($nuevas.Count) ubicaciones:"
Show-Entradas -Entradas $nuevas -Resaltar $cidrNuevo

$verbo = if ($sustituye) { 'actualizada' } else { 'anadida' }
Invoke-Aplicar -Respaldo $respaldo -Resumen "Ubicacion '$Nombre' ($cidrNuevo) $verbo. El puerto 22 la acepta."
