$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) {
    throw "Не найден системный компилятор C#: $csc"
}
$source = Join-Path $projectRoot 'src\Launcher.cs'
$icon = Join-Path $projectRoot 'src\assets\app.ico'
$output = Join-Path $projectRoot 'GTNH-Migrator.exe'

$arguments = @(
    '/nologo',
    '/target:winexe',
    '/optimize+',
    '/platform:anycpu',
    '/codepage:65001',
    '/r:System.dll',
    '/r:System.Windows.Forms.dll',
    ('/win32icon:' + $icon),
    ('/out:' + $output),
    $source
)
& $csc @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Компиляция Launcher.cs завершилась с кодом $LASTEXITCODE."
}
Write-Host ("Собрано: " + $output)
