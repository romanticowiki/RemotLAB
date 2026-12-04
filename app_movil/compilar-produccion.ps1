<#
.SINOPSIS
Compila la app de produccion: la que pide acceso con usuario y contrasena.

.DESCRIPCION
Es la version que va al telefono para la presentacion y para el uso normal.
Lleva incrustada la direccion del servidor para que nadie tenga que teclearla,
y NO lleva ningun token: la pantalla de Acceso funciona como debe. El
administrador entra con Supabase (URL y clave publicable con valores por
omision; se pueden cambiar con AR_SUPABASE_URL, AR_SUPABASE_KEY y
AR_DOMINIO_CORREO). No existe ya una version de pruebas que entre sin acceso.

La Function URL del encendido va incrustada para que nadie tenga que
teclearla. NO es un secreto: desde el apply su puerta es el JWT de Supabase mas
el permiso, no un token compartido. Se cambia con -LambdaUrl.

Esta es la que tiene que quedar instalada.
#>
[CmdletBinding()]
param(
    [string]$Servidor = "https://lab.aulasremotas.net",
    [string]$LambdaUrl = "https://qjf2jsmrdtcam4y2hkkxs5vkli0qeudo.lambda-url.us-east-1.on.aws/",
    [switch]$Instalar
)

$ErrorActionPreference = 'Stop'

Write-Host "Compilando PRODUCCION (pide acceso con usuario y contrasena)..." -ForegroundColor Cyan
flutter build apk --release `
    --dart-define="AR_SERVIDOR=$Servidor" `
    --dart-define="AR_LAMBDA_URL=$LambdaUrl"

$apk = "build\app\outputs\flutter-apk\app-release.apk"
Write-Host "Listo: $apk" -ForegroundColor Green

if ($Instalar) {
    $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
    Write-Host "Instalando (conserva los datos del telefono)..." -ForegroundColor Cyan
    & $adb install -r $apk
}
