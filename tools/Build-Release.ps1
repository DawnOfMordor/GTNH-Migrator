[CmdletBinding()]
param(
    [string]$OutputDirectory = '',
    [string]$ExpectedTag = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$projectRoot = Split-Path -Parent $PSScriptRoot
$corePath = Join-Path $projectRoot 'src\GtnhMigrator.Core.psm1'
$launcherSource = Join-Path $projectRoot 'src\Launcher.cs'
$launcherPath = Join-Path $projectRoot 'GTNH-Migrator.exe'

$coreText = [IO.File]::ReadAllText($corePath, [Text.Encoding]::UTF8)
$toolMatch = [regex]::Match($coreText, '\$script:ToolVersion\s*=\s*''([^'']+)''')
if (-not $toolMatch.Success) { throw 'Не удалось определить $script:ToolVersion из GtnhMigrator.Core.psm1.' }
$version = $toolMatch.Groups[1].Value.Trim()

$launcherText = [IO.File]::ReadAllText($launcherSource, [Text.Encoding]::UTF8)
$fileVersionMatch = [regex]::Match($launcherText, 'AssemblyFileVersion\("([0-9]+(?:\.[0-9]+)*)"\)')
if (-not $fileVersionMatch.Success) { throw 'Не найдена AssemblyFileVersion в Launcher.cs.' }
$launcherVersion = $fileVersionMatch.Groups[1].Value
if ($launcherVersion -ne "$version.0") {
    throw "Версии не согласованы: ToolVersion=$version, AssemblyFileVersion=$launcherVersion."
}
if (-not [string]::IsNullOrWhiteSpace($ExpectedTag) -and $ExpectedTag -ne "v$version") {
    throw "Тег $ExpectedTag не соответствует версии проекта. Ожидается v$version."
}

if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $projectRoot 'release'
} else {
    $OutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
}
[void][IO.Directory]::CreateDirectory($OutputDirectory)

Write-Host 'Сборка GTNH-Migrator.exe…'
& (Join-Path $PSScriptRoot 'Build-Launcher.ps1')
if (-not [IO.File]::Exists($launcherPath)) { throw "Launcher не собран: $launcherPath" }

$stageRoot = Join-Path ([IO.Path]::GetTempPath()) ('gtnh-migrator-release-' + [Guid]::NewGuid().ToString('N'))
$stageApp = Join-Path $stageRoot 'GTNH-Migrator'
$result = $null
try {
    [void][IO.Directory]::CreateDirectory($stageApp)
foreach ($fileName in @('GTNH-Migrator.exe', 'Invoke-GtnhMigration.ps1', 'Start.cmd', 'LICENSE')) {
        $source = Join-Path $projectRoot $fileName
        if (-not [IO.File]::Exists($source)) { throw "Не найден обязательный файл релиза: $fileName" }
        Copy-Item -LiteralPath $source -Destination (Join-Path $stageApp $fileName)
    }
    foreach ($directoryName in @('src')) {
        $source = Join-Path $projectRoot $directoryName
        if (-not [IO.Directory]::Exists($source)) { throw "Не найден обязательный каталог релиза: $directoryName" }
        Copy-Item -LiteralPath $source -Destination (Join-Path $stageApp $directoryName) -Recurse
    }

    $stageProfiles = Join-Path $stageApp 'profiles'
    [void][IO.Directory]::CreateDirectory((Join-Path $stageProfiles 'defaults'))
    Copy-Item -LiteralPath (Join-Path $projectRoot 'profiles\wiki-default.profile.json') -Destination (Join-Path $stageProfiles 'wiki-default.profile.json')
    Copy-Item -LiteralPath (Join-Path $projectRoot 'profiles\defaults\wiki-default.profile.json') -Destination (Join-Path $stageProfiles 'defaults\wiki-default.profile.json')

    $forbidden = @(Get-ChildItem -LiteralPath $stageApp -Force -Recurse | Where-Object {
        $_.FullName -match '\\(\.git|\.github|release|backups|logs|\.backups|\.state)(\\|$)' -or $_.Name -like '*.tmp' -or $_.Name -like 'my-*.profile.json'
    })
    if ($forbidden.Count -gt 0) {
        throw 'В релизную сборку попали служебные или пользовательские данные.'
    }
    $allowedTopLevel = @('GTNH-Migrator.exe', 'Invoke-GtnhMigration.ps1', 'Start.cmd', 'LICENSE', 'src', 'profiles')
    $unexpected = @(Get-ChildItem -LiteralPath $stageApp -Force | Where-Object { $allowedTopLevel -notcontains $_.Name })
    if ($unexpected.Count -gt 0) {
        throw ('В релизную сборку попали лишние файлы: ' + (($unexpected | ForEach-Object { $_.Name }) -join ', '))
    }

    $zipName = "GTNH-Migrator-$version.zip"
    $zipPath = Join-Path $OutputDirectory $zipName
    $checksumPath = "$zipPath.sha256"
    if ([IO.File]::Exists($zipPath)) { [IO.File]::Delete($zipPath) }
    if ([IO.File]::Exists($checksumPath)) { [IO.File]::Delete($checksumPath) }
    Compress-Archive -LiteralPath $stageApp -DestinationPath $zipPath -CompressionLevel Optimal -Force

    $hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText($checksumPath, ("$hash  $zipName`n"), [Text.UTF8Encoding]::new($false))
    $result = [pscustomobject]@{
        Version      = $version
        Tag          = "v$version"
        ZipPath      = $zipPath
        ChecksumPath = $checksumPath
        Sha256       = $hash
    }
    Write-Host ("Собрано: {0} ({1} байт)" -f $zipPath, (Get-Item -LiteralPath $zipPath).Length)
    Write-Host ("SHA-256: {0}" -f $hash)
} finally {
    if ([IO.Directory]::Exists($stageRoot)) {
        Remove-Item -LiteralPath $stageRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

return $result
