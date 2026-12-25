Set-StrictMode -Version 2.0

$script:ToolVersion = '0.5.9'
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:GtnhLanguageCode = 'ru_RU'
$script:GtnhLocaleCache = @{}

function ConvertTo-GtnhLanguageCode {
    param([AllowNull()][AllowEmptyString()][string]$Language)
    if ([string]::IsNullOrWhiteSpace($Language)) { return 'ru_RU' }
    switch -Regex ($Language.Trim()) {
        '^(?i)ru(?:_RU|-RU)?$' { return 'ru_RU' }
        '^(?i)en(?:_US|-US)?$' { return 'en_US' }
        default { throw "Неподдерживаемый язык интерфейса: $Language. Доступны ru_RU и en_US." }
    }
}

function Get-GtnhLocaleData {
    param([Parameter(Mandatory = $true)][string]$Code)
    if ($script:GtnhLocaleCache.ContainsKey($Code)) { return $script:GtnhLocaleCache[$Code] }
    $path = Join-Path $PSScriptRoot "locales\$Code.json"
    if (-not [IO.File]::Exists($path)) { throw "Не найден файл локализации: $path" }
    $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $exact = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
    if ($null -ne $raw.exact) {
        foreach ($entry in @($raw.exact)) { $exact[[string]$entry.source] = [string]$entry.target }
    }
    $patterns = @()
    if ($null -ne $raw.patterns) {
        $patterns = @($raw.patterns | ForEach-Object { [pscustomobject]@{ Pattern = [string]$_.pattern; Replacement = [string]$_.replacement } })
    }
    $data = [pscustomobject]@{
        Code     = $Code
        Name     = [string]$raw.name
        Exact    = $exact
        Patterns = $patterns
    }
    $script:GtnhLocaleCache[$Code] = $data
    return $data
}

function Set-GtnhLanguage {
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Language = 'ru_RU')
    $code = ConvertTo-GtnhLanguageCode $Language
    $null = Get-GtnhLocaleData $code
    $script:GtnhLanguageCode = $code
}

function Get-GtnhLanguage {
    return $script:GtnhLanguageCode
}

function Get-GtnhLanguageName {
    $data = Get-GtnhLocaleData $script:GtnhLanguageCode
    return $data.Name
}

function Get-GtnhText {
    param(
        [AllowNull()][AllowEmptyString()][string]$Text,
        [object[]]$Arguments = @()
    )
    if ($null -eq $Text -or $Text.Length -eq 0) { return $Text }
    $result = $Text
    if ($script:GtnhLanguageCode -ne 'ru_RU') {
        $data = Get-GtnhLocaleData $script:GtnhLanguageCode
        if ($data.Exact.ContainsKey($Text)) {
            $result = $data.Exact[$Text]
        } else {
            foreach ($rule in $data.Patterns) {
                if ([regex]::IsMatch($Text, $rule.Pattern)) {
                    $result = [regex]::Replace($Text, $rule.Pattern, $rule.Replacement)
                    break
                }
            }
            if ([string]::Equals($result, $Text, [StringComparison]::Ordinal) -and $Text.Contains("`n")) {
                $parts = [regex]::Split($Text, '(\r?\n)')
                for ($i = 0; $i -lt $parts.Count; $i++) {
                    if ($parts[$i] -eq "`n" -or $parts[$i] -eq "`r`n" -or [string]::IsNullOrEmpty($parts[$i])) { continue }
                    $parts[$i] = Get-GtnhText -Text $parts[$i]
                }
                $result = $parts -join ''
            }
        }
    }
    if ($Arguments.Count -gt 0) {
        return [string]::Format([Globalization.CultureInfo]::InvariantCulture, $result, $Arguments)
    }
    return $result
}

function Get-GtnhIssueText {
    param([Parameter(Mandatory = $true)]$Issue)
    if ($script:GtnhLanguageCode -eq 'ru_RU') { return [string]$Issue.Message }
    $path = if ([string]::IsNullOrWhiteSpace([string]$Issue.Path)) { '—' } else { [string]$Issue.Path }
    $rule = if ([string]::IsNullOrWhiteSpace([string]$Issue.RuleId)) { '—' } else { [string]$Issue.RuleId }
    switch ([string]$Issue.Kind) {
        'DestinationIsDirectory' { return ('Destination "{0}" is a directory.' -f $path) }
        'DestinationIsLink' { return ('Destination "{0}" is a symbolic link or junction; such paths are not supported.' -f $path) }
        'DestinationMissing' { return ('For file "{0}", destination must include a file name.' -f $path) }
        'DestinationPrefixConflict' { return ('Destination "{0}" is nested under a path that another rule should turn into a file.' -f $path) }
        'DestinationReadError' { return ('Could not read destination "{0}".' -f $path) }
        'DirectoryNoMatches' { return ('Rule "{0}" selected no files in folder "{1}".' -f $rule, $path) }
        'DuplicateDestination' { return ('Destination "{0}" is already used by another rule (case-insensitive match).' -f $path) }
        'DuplicateRuleId' { return ('Rule id "{0}" is duplicated in the base and unique rules. Rename the rule.' -f $rule) }
        'EmptyGlob' { return ('The glob "{0}" matched no files.' -f $path) }
        'EmptyOptionalGlob' { return ('Optional glob "{0}" matched no files; rule skipped.' -f $path) }
        'MissingSource' { return ('Required source "{0}" was not found.' -f $path) }
        'OptionalSourceMissing' { return ('Optional source "{0}" was not found or is empty; rule skipped.' -f $path) }
        'RollbackBackupChanged' { return ('The backup of "{0}" is corrupted.' -f $path) }
        'RollbackBackupMissing' { return ('The backup of "{0}" is missing.' -f $path) }
        'RollbackTargetChanged' { return ('File "{0}" changed or is missing after migration.' -f $path) }
        'SkippedSourceLink' { return ('Link or junction skipped (not supported): {0}.' -f $path) }
        'SourceIsLink' { return ('Source "{0}" is a symbolic link or junction; this is not supported.' -f $path) }
        'SourceReadError' { return ('Could not read source file "{0}".' -f $path) }
        'SourceScanError' { return ('Could not read folder "{0}".' -f $path) }
        'TargetParentConflict' { return ('A parent of destination "{0}" is a file or link.' -f $path) }
        default { return (Get-GtnhText ([string]$Issue.Message)) }
    }
}

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------

function Set-GtnhProgress {
    param(
        [hashtable]$ProgressState,
        [string]$Phase,
        [string]$Detail,
        [int]$Done = 0,
        [int]$Total = 0,
        [bool]$Determinate = $false
    )
    if ($null -eq $ProgressState) { return }
    $ProgressState['Phase'] = $Phase
    $ProgressState['Detail'] = $Detail
    $ProgressState['Done'] = $Done
    $ProgressState['Total'] = $Total
    $ProgressState['Determinate'] = $Determinate
}

function Assert-GtnhNotCancelled {
    param([hashtable]$ProgressState = $null)
    if ($null -ne $ProgressState -and [bool]$ProgressState['CancelRequested']) {
        throw (New-Object System.OperationCanceledException('Проверка отменена пользователем.'))
    }
}

function ConvertTo-GtnhFullPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Путь не может быть пустым.' }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path.Trim())
    if ($expanded.StartsWith('\\?\UNC\', [StringComparison]::OrdinalIgnoreCase)) {
        $expanded = '\\' + $expanded.Substring(8)
    } elseif ($expanded.StartsWith('\\?\')) {
        $expanded = $expanded.Substring(4)
    }
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $base = (Get-Location -PSProvider FileSystem).ProviderPath
        $expanded = [IO.Path]::Combine($base, $expanded)
    }
    $full = [IO.Path]::GetFullPath($expanded)
    if ($full.Length -gt 3) { $full = $full.TrimEnd([char[]]@('\')) }
    if ($full -match '^[A-Za-z]:$') { $full += '\' }
    return $full
}

function ConvertTo-GtnhExtendedPath {
    param([Parameter(Mandatory = $true)][string]$FullPath)
    if ($FullPath.StartsWith('\\?\')) { return $FullPath }
    if ($FullPath.StartsWith('\\')) { return '\\?\UNC\' + $FullPath.Substring(2) }
    return '\\?\' + $FullPath
}

function Join-GtnhFullPath {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [AllowEmptyString()][string]$Relative = ''
    )
    if ([string]::IsNullOrEmpty($Relative)) { return $Root }
    $prefix = $Root
    if (-not $prefix.EndsWith('\')) { $prefix += '\' }
    return $prefix + $Relative.Replace('/', '\')
}

function Test-GtnhPathIsSameOrInside {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Parent
    )
    if ([string]::Equals($Path, $Parent, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $prefix = $Parent
    if (-not $prefix.EndsWith('\')) { $prefix += '\' }
    return $Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-SafeGtnhRelativePath {
    param(
        [AllowNull()][AllowEmptyString()][string]$Value,
        [Parameter(Mandatory = $true)][string]$Label,
        [switch]$AllowEmpty,
        [switch]$AllowWildcards
    )
    if ($null -eq $Value) { throw "$Label`: путь не указан." }
    $s = $Value.Trim()
    if ($s.StartsWith('/') -or $s.StartsWith('\')) {
        throw "$Label`: путь должен быть относительным, без ведущего слеша: $Value"
    }
    $s = $s.Replace('\', '/')
    $segments = @($s -split '/')
    $clean = New-Object System.Collections.Generic.List[string]
    $badChars = if ($AllowWildcards) { '<>:"|' } else { '<>:"|?*' }
    foreach ($segment in $segments) {
        if ($segment -eq '' -or $segment -eq '.') { continue }
        if ($segment -eq '..') { throw "$Label`: переход на уровень выше (..) запрещён: $Value" }
        if ($segment.IndexOfAny($badChars.ToCharArray()) -ge 0) {
            throw "$Label`: недопустимые символы в пути: $Value"
        }
        if ($segment -match '[\x00-\x1f]') { throw "$Label`: управляющие символы в пути запрещены." }
        if ($segment.EndsWith('.') -or $segment.EndsWith(' ')) {
            throw "$Label`: сегмент пути не может заканчиваться точкой или пробелом: $segment"
        }
        $clean.Add($segment)
    }
    if ($clean.Count -eq 0) {
        if ($AllowEmpty) { return '' }
        throw "$Label`: путь не указан."
    }
    return ($clean.ToArray() -join '/')
}

function ConvertTo-GtnhGlobRegex {
    param([Parameter(Mandatory = $true)][string]$Pattern)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('^')
    $i = 0
    while ($i -lt $Pattern.Length) {
        $ch = $Pattern[$i]
        if ($ch -eq '*') {
            if (($i + 1) -lt $Pattern.Length -and $Pattern[$i + 1] -eq '*') {
                $i++
                if (($i + 1) -lt $Pattern.Length -and $Pattern[$i + 1] -eq '/') {
                    $i++
                    [void]$sb.Append('(?:.*/)?')
                } else {
                    [void]$sb.Append('.*')
                }
            } else {
                [void]$sb.Append('[^/]*')
            }
        } elseif ($ch -eq '?') {
            [void]$sb.Append('[^/]')
        } else {
            [void]$sb.Append([Regex]::Escape([string]$ch))
        }
        $i++
    }
    [void]$sb.Append('$')
    $options = [Text.RegularExpressions.RegexOptions]::IgnoreCase -bor [Text.RegularExpressions.RegexOptions]::CultureInvariant
    return New-Object Regex($sb.ToString(), $options)
}

function Test-GtnhAnyRegex {
    param([string]$Value, [object[]]$Regexes)
    foreach ($rx in @($Regexes)) {
        if ($null -ne $rx -and $rx.IsMatch($Value)) { return $true }
    }
    return $false
}

function Get-GtnhPathKind {
    param([Parameter(Mandatory = $true)][string]$FullPath)
    $ext = ConvertTo-GtnhExtendedPath $FullPath
    $isDir = [IO.Directory]::Exists($ext)
    $isFile = [IO.File]::Exists($ext)
    if (-not $isDir -and -not $isFile) { return 'Missing' }
    $attr = [IO.File]::GetAttributes($ext)
    if (($attr -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        if ($isDir) { return 'ReparseDirectory' }
        return 'ReparseFile'
    }
    if ($isDir) { return 'Directory' }
    return 'File'
}

function Test-GtnhRuleSourceIsDirectory {
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string]$SourceRoot,
        [AllowNull()][AllowEmptyString()][string]$Source
    )
    if ([string]::IsNullOrWhiteSpace($Source) -or $Source.Trim() -eq '.') { return $true }
    if ($Source.IndexOfAny([char[]]@('*', '?')) -ge 0) { return $false }
    $kind = 'Missing'
    if (-not [string]::IsNullOrWhiteSpace($SourceRoot)) {
        try {
            $full = Join-GtnhFullPath -Root (ConvertTo-GtnhFullPath $SourceRoot) -Relative $Source
            $kind = Get-GtnhPathKind $full
        } catch { $kind = 'Missing' }
    }
    if ($kind -eq 'Directory' -or $kind -eq 'ReparseDirectory') { return $true }
    if ($kind -eq 'File' -or $kind -eq 'ReparseFile') { return $false }
    $leaf = @($Source.Replace('\', '/').TrimEnd('/') -split '/')[-1]
    return ($leaf -ne '' -and $leaf -ne '.' -and -not $leaf.Contains('.'))
}

function Resolve-GtnhMinecraftRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)
    $full = ConvertTo-GtnhFullPath $Path
    $leaf = [IO.Path]::GetFileName($full)
    if ([string]::Equals($leaf, '.minecraft', [StringComparison]::OrdinalIgnoreCase)) {
        if ((Get-GtnhPathKind $full) -ne 'Directory') { throw "Папка .minecraft не найдена: $full" }
        return $full
    }
    $child = Join-GtnhFullPath -Root $full -Relative '.minecraft'
    if ((Get-GtnhPathKind $child) -eq 'Directory') { return $child }
    throw "Укажите папку .minecraft внутри инстанса: $full"
}

function Get-GtnhFileSha256 {
    param([Parameter(Mandatory = $true)][string]$FullPath)
    $ext = ConvertTo-GtnhExtendedPath $FullPath
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::Open(
            $ext,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
        )
        try {
            $bytes = $sha.ComputeHash($stream)
            return ([BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
        } finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

function New-GtnhIssue {
    param(
        [ValidateSet('Error', 'Warning')][string]$Severity,
        [string]$Kind,
        [AllowNull()][string]$RuleId,
        [AllowNull()][string]$Path,
        [string]$Message
    )
    return [pscustomobject]@{
        Severity = $Severity
        Kind     = $Kind
        RuleId   = $RuleId
        Path     = $Path
        Message  = $Message
    }
}

function Get-GtnhActionLabel {
    param([string]$Action)
    switch ($Action) {
        'add'       { return 'Добавить' }
        'replace'   { return 'Заменить' }
        'skip'      { return 'Пропустить' }
        'unchanged' { return 'Без изменений' }
        default     { return $Action }
    }
}

function Get-GtnhRuleResultLabel {
    param([string]$Action, [int]$AddCount = 0)
    switch ($Action) {
        'add'       { return 'Добавить' }
        'replace'   { if ($AddCount -gt 0) { return 'Добавить и заменить' } return 'Заменить' }
        'skip'      { return 'Пропустить' }
        'unchanged' { return 'Без изменений' }
        'error'     { return 'Ошибка' }
        default     { return $Action }
    }
}

function Format-GtnhSize {
    param([long]$Bytes)
    if ($Bytes -ge 1GB) { return (Get-GtnhText '{0:N2} ГБ' -Arguments @(($Bytes / 1GB))) }
    if ($Bytes -ge 1MB) { return (Get-GtnhText '{0:N1} МБ' -Arguments @(($Bytes / 1MB))) }
    if ($Bytes -ge 1KB) { return (Get-GtnhText '{0:N1} КБ' -Arguments @(($Bytes / 1KB))) }
    return (Get-GtnhText '{0} Б' -Arguments @($Bytes))
}

function Get-GtnhDefaultBackupRoot {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$AppRoot)
    if (-not [string]::IsNullOrWhiteSpace($env:GTNH_MIGRATOR_BACKUP_ROOT)) {
        return ConvertTo-GtnhFullPath $env:GTNH_MIGRATOR_BACKUP_ROOT
    }
    $candidates = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'GTNH-Migrator\backups'))
    }
    $candidates.Add((Join-Path (ConvertTo-GtnhFullPath $AppRoot) 'backups'))
    foreach ($candidate in $candidates) {
        try {
            [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $candidate))
            return $candidate
        } catch { continue }
    }
    return $candidates[$candidates.Count - 1]
}

# ---------------------------------------------------------------------------
#  Rule profiles
# ---------------------------------------------------------------------------

function Read-GtnhProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$AllowEmpty,
        [string[]]$ExtendsStack = @()
    )

    $full = ConvertTo-GtnhFullPath $Path
    if (-not [IO.File]::Exists((ConvertTo-GtnhExtendedPath $full))) {
        throw "Профиль правил не найден: $full"
    }
    try {
        $text = [IO.File]::ReadAllText((ConvertTo-GtnhExtendedPath $full), [Text.Encoding]::UTF8)
        $raw = $text | ConvertFrom-Json
    } catch {
        throw "Не удалось разобрать JSON профиля «$full»: $($_.Exception.Message)"
    }
    if ($null -eq $raw -or $raw -isnot [Management.Automation.PSCustomObject]) {
        throw 'Профиль должен быть JSON-объектом.'
    }

    $schemaProp = $raw.PSObject.Properties['schemaVersion']
    if ($null -eq $schemaProp -or $schemaProp.Value -ne 1) {
        throw 'Поддерживается только schemaVersion = 1.'
    }
    $nameProp = $raw.PSObject.Properties['name']
    if ($null -eq $nameProp -or [string]::IsNullOrWhiteSpace([string]$nameProp.Value)) {
        throw 'В профиле не указано поле name.'
    }
    $desc = ''
    $descProp = $raw.PSObject.Properties['description']
    if ($null -ne $descProp -and $null -ne $descProp.Value) { $desc = [string]$descProp.Value }

    $rulesProp = $raw.PSObject.Properties['rules']
    if ($null -eq $rulesProp -or $null -eq $rulesProp.Value) {
        throw 'В профиле нет списка rules.'
    }
    $rawRules = @($rulesProp.Value)
    $extendsProp = $raw.PSObject.Properties['extends']
    $extendsId = $null
    $baseProfile = $null
    if ($null -ne $extendsProp -and $null -ne $extendsProp.Value -and -not [string]::IsNullOrWhiteSpace([string]$extendsProp.Value)) {
        $extendsId = ([string]$extendsProp.Value).Trim()
        if ($extendsId -notmatch '^[A-Za-z0-9_.-]+$') {
            throw 'Поле extends должно содержать идентификатор базового профиля.'
        }
        if ($extendsId -ne 'wiki-default') {
            throw "Пользовательский профиль может расширять только базовый профиль wiki-default."
        }
        if ($ExtendsStack -contains $full) { throw 'Циклическое наследование профилей.' }
        $basePath = Join-GtnhFullPath -Root ([IO.Path]::GetDirectoryName($full)) -Relative 'wiki-default.profile.json'
        if (-not [IO.File]::Exists((ConvertTo-GtnhExtendedPath $basePath))) {
            throw "Не найден базовый профиль wiki default рядом с пользовательским: $basePath"
        }
        $baseProfile = Read-GtnhProfile -Path $basePath -ExtendsStack ($ExtendsStack + $full)
        if ($null -ne $baseProfile.Extends) { throw 'Базовый профиль wiki default не должен сам расширять другой профиль.' }
    }
    if ($rawRules.Count -eq 0 -and $null -eq $baseProfile -and -not $AllowEmpty) { throw 'Профиль не содержит ни одного правила.' }

    $normalizedRules = New-Object System.Collections.Generic.List[object]
    $seenIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $number = 0
    foreach ($rule in $rawRules) {
        $number++
        if ($null -eq $rule -or $rule -isnot [Management.Automation.PSCustomObject]) {
            throw "Правило №$number должно быть JSON-объектом."
        }
        $idProp = $rule.PSObject.Properties['id']
        if ($null -eq $idProp -or [string]::IsNullOrWhiteSpace([string]$idProp.Value)) {
            throw "Правило №$number`: не указано поле id."
        }
        $id = [string]$idProp.Value
        if ($id -notmatch '^[A-Za-z0-9_.-]+$') {
            throw "Правило «$id»: id может содержать только латиницу, цифры, точку, дефис и подчёркивание."
        }
        if (-not $seenIds.Add($id)) { throw "Правило «$id»: id повторяется." }

        $title = $id
        $titleProp = $rule.PSObject.Properties['title']
        if ($null -ne $titleProp -and -not [string]::IsNullOrWhiteSpace([string]$titleProp.Value)) {
            $title = [string]$titleProp.Value
        }
        $sourceProp = $rule.PSObject.Properties['source']
        if ($null -eq $sourceProp -or $null -eq $sourceProp.Value) { throw "Правило «$id»: не указан source." }
        $destProp = $rule.PSObject.Properties['destination']
        if ($null -eq $destProp -or $null -eq $destProp.Value) { throw "Правило «$id»: не указан destination." }
        $modeProp = $rule.PSObject.Properties['mode']
        if ($null -eq $modeProp -or [string]::IsNullOrWhiteSpace([string]$modeProp.Value)) { throw "Правило «$id»: не указан mode." }
        $mode = ([string]$modeProp.Value).ToLowerInvariant()
        if ($mode -ne 'replace' -and $mode -ne 'add') {
            throw "Правило «$id»: mode должен быть `"replace`" или `"add`"."
        }

        $source = ConvertTo-SafeGtnhRelativePath -Value ([string]$sourceProp.Value) -Label "Правило «$id», source" -AllowEmpty -AllowWildcards
        $destination = ConvertTo-SafeGtnhRelativePath -Value ([string]$destProp.Value) -Label "Правило «$id», destination" -AllowEmpty

        $include = New-Object System.Collections.Generic.List[string]
        $includeProp = $rule.PSObject.Properties['include']
        if ($null -ne $includeProp -and $null -ne $includeProp.Value) {
            foreach ($pattern in @($includeProp.Value)) {
                if ($pattern -isnot [string]) { throw "Правило «$id»: include должен содержать строки." }
                $include.Add((ConvertTo-SafeGtnhRelativePath -Value $pattern -Label "Правило «$id», include" -AllowWildcards))
            }
        }
        $exclude = New-Object System.Collections.Generic.List[string]
        $excludeProp = $rule.PSObject.Properties['exclude']
        if ($null -ne $excludeProp -and $null -ne $excludeProp.Value) {
            foreach ($pattern in @($excludeProp.Value)) {
                if ($pattern -isnot [string]) { throw "Правило «$id»: exclude должен содержать строки." }
                $exclude.Add((ConvertTo-SafeGtnhRelativePath -Value $pattern -Label "Правило «$id», exclude" -AllowWildcards))
            }
        }
        $required = $true
        $requiredProp = $rule.PSObject.Properties['required']
        if ($null -ne $requiredProp -and $null -ne $requiredProp.Value) {
            if ($requiredProp.Value -isnot [bool]) { throw "Правило «$id»: required должен быть true или false." }
            $required = [bool]$requiredProp.Value
        }
        $enabled = $true
        $enabledProp = $rule.PSObject.Properties['enabled']
        if ($null -ne $enabledProp -and $null -ne $enabledProp.Value) {
            if ($enabledProp.Value -isnot [bool]) { throw "Правило «$id»: enabled должен быть true или false." }
            $enabled = [bool]$enabledProp.Value
        }

        $normalizedRules.Add([pscustomobject]@{
            Id          = $id
            Title       = $title
            Source      = $source
            Destination = $destination
            Mode        = $mode
            Include     = @($include.ToArray())
            Exclude     = @($exclude.ToArray())
            Required    = $required
            Enabled     = $enabled
            Origin      = if ($null -ne $baseProfile) { 'custom' } else { 'profile' }
        })
    }
    $ownEnabledCount = @($normalizedRules.ToArray() | Where-Object { $_.Enabled }).Count
    if ($null -eq $baseProfile -and $ownEnabledCount -eq 0 -and -not $AllowEmpty) { throw 'В профиле нет ни одного включённого правила.' }
    $allRules = New-Object System.Collections.Generic.List[object]
    $baseEnabledCount = 0
    if ($null -ne $baseProfile) {
        foreach ($baseRule in @($baseProfile.Rules)) {
            $baseRule.Origin = 'base'
            if ($baseRule.Enabled) { $baseEnabledCount++ }
            $allRules.Add($baseRule)
        }
    }
    foreach ($ownRule in @($normalizedRules.ToArray())) { $allRules.Add($ownRule) }
    $enabledCount = @($allRules.ToArray() | Where-Object { $_.Enabled }).Count
    if ($enabledCount -eq 0 -and -not $AllowEmpty) { throw 'В профиле нет ни одного включённого правила.' }

    return [pscustomobject]@{
        SchemaVersion    = 1
        Name             = [string]$nameProp.Value
        Description      = $desc
        Rules            = @($allRules.ToArray())
        EnabledRuleCount = $enabledCount
        SourcePath       = $full
        Extends          = $extendsId
        BaseProfileName  = if ($null -ne $baseProfile) { $baseProfile.Name } else { $null }
        BaseRuleCount    = $baseEnabledCount
        OwnRuleCount     = $ownEnabledCount
        OwnRules         = @($normalizedRules.ToArray())
    }
}

function ConvertTo-GtnhRulePayload {
    param([Parameter(Mandatory = $true)]$Rule)
    $payload = [ordered]@{
        id          = [string]$Rule.Id
        title       = [string]$Rule.Title
        source      = [string]$Rule.Source
        destination = [string]$Rule.Destination
        mode        = [string]$Rule.Mode
    }
    $include = @($Rule.Include | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    $exclude = @($Rule.Exclude | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($include.Count -gt 0) { $payload.include = @($include) }
    if ($exclude.Count -gt 0) { $payload.exclude = @($exclude) }
    $payload.required = [bool]$Rule.Required
    $payload.enabled = [bool]$Rule.Enabled
    return $payload
}

function Save-GtnhBaseProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Rules,
        [string]$BackupDirectory = ''
    )

    $full = ConvertTo-GtnhFullPath $Path
    $extFull = ConvertTo-GtnhExtendedPath $full
    if (-not [IO.File]::Exists($extFull)) { throw "Базовый профиль не найден: $full" }
    $existing = Read-GtnhProfile -Path $full
    if (-not [string]::IsNullOrWhiteSpace([string]$existing.Extends)) {
        throw 'Редактор базы принимает только профиль wiki-default без extends.'
    }

    $rulesArray = @($Rules)
    $seenDestinations = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($rule in $rulesArray) {
        if (-not [bool]$rule.Enabled) { continue }
        $destination = [string]$rule.Destination
        if ([string]::IsNullOrEmpty($destination)) { continue }
        if ($seenDestinations.ContainsKey($destination)) {
            throw "Назначение «$destination» уже используется правилом «$($seenDestinations[$destination])». Укажите разные пути назначения."
        }
        $seenDestinations[$destination] = [string]$rule.Id
    }

    $payloadRules = New-Object System.Collections.Generic.List[object]
    foreach ($rule in $rulesArray) { $payloadRules.Add((ConvertTo-GtnhRulePayload -Rule $rule)) }
    $payload = [ordered]@{
        schemaVersion = 1
        name          = [string]$existing.Name
        description   = [string]$existing.Description
        rules         = @($payloadRules.ToArray())
    }
    $json = $payload | ConvertTo-Json -Depth 14
    $directory = [IO.Path]::GetDirectoryName($full)
    $leaf = [IO.Path]::GetFileName($full)
    $tempPath = Join-Path $directory ('.' + $leaf + '.' + [Guid]::NewGuid().ToString('N') + '.tmp')
    $extTemp = ConvertTo-GtnhExtendedPath $tempPath
    try {
        [IO.File]::WriteAllText($extTemp, $json, $script:Utf8NoBom)
        $validated = Read-GtnhProfile -Path $tempPath
        if ([int]$validated.EnabledRuleCount -eq 0) { throw 'В профиле нет ни одного включённого правила.' }
    } catch {
        if ([IO.File]::Exists($extTemp)) { [IO.File]::Delete($extTemp) }
        throw
    }

    $backupFull = if ([string]::IsNullOrWhiteSpace($BackupDirectory)) {
        ConvertTo-GtnhFullPath (Join-Path $directory '.backups')
    } else {
        ConvertTo-GtnhFullPath $BackupDirectory
    }
    $backupExt = ConvertTo-GtnhExtendedPath $backupFull
    [void][IO.Directory]::CreateDirectory($backupExt)
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
    $backupName = 'wiki-default-{0}-{1}.json' -f $stamp, ([Guid]::NewGuid().ToString('N').Substring(0, 8))
    $backupPath = Join-GtnhFullPath -Root $backupFull -Relative $backupName
    [IO.File]::Copy($extFull, (ConvertTo-GtnhExtendedPath $backupPath), $false)

    try {
        [IO.File]::Copy($extTemp, $extFull, $true)
    } catch {
        $replaceError = $_
        try { [IO.File]::Copy((ConvertTo-GtnhExtendedPath $backupPath), $extFull, $true) } catch { }
        throw "Не удалось сохранить базовый профиль: $($replaceError.Exception.Message)"
    } finally {
        if ([IO.File]::Exists($extTemp)) { [IO.File]::Delete($extTemp) }
    }
    $saved = Read-GtnhProfile -Path $full
    return [pscustomobject]@{
        Profile    = $saved
        BackupPath = $backupPath
    }
}

function Reset-GtnhBaseProfile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$StockPath,
        [string]$BackupDirectory = ''
    )
    $stock = Read-GtnhProfile -Path $StockPath
    if (-not [string]::IsNullOrWhiteSpace([string]$stock.Extends)) {
        throw 'Эталонный профиль для сброса не должен расширять другой профиль.'
    }
    return Save-GtnhBaseProfile -Path $Path -Rules @($stock.Rules) -BackupDirectory $BackupDirectory
}

function Get-GtnhProfiles {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ProfileDirectory)
    $dir = ConvertTo-GtnhFullPath $ProfileDirectory
    $result = New-Object System.Collections.Generic.List[object]
    if (-not [IO.Directory]::Exists((ConvertTo-GtnhExtendedPath $dir))) { return @() }
    $files = @([IO.Directory]::GetFiles((ConvertTo-GtnhExtendedPath $dir), '*.json') | Sort-Object)
    foreach ($file in $files) {
        $display = [IO.Path]::GetFileNameWithoutExtension($file)
        $fileName = [IO.Path]::GetFileName($file)
        try {
            $profile = Read-GtnhProfile -Path $file
            $isBase = [string]::Equals($fileName, 'wiki-default.profile.json', [StringComparison]::OrdinalIgnoreCase)
            if (-not $isBase -and [string]::IsNullOrWhiteSpace([string]$profile.Extends)) {
                throw 'Пользовательский профиль должен расширять wiki-default.'
            }
            if ($isBase -and -not [string]::IsNullOrWhiteSpace([string]$profile.Extends)) {
                throw 'Базовый профиль wiki default не должен расширять другой профиль.'
            }
            $result.Add([pscustomobject]@{
                Path        = $profile.SourcePath
                FileName    = $fileName
                DisplayName = $profile.Name
                Description = $profile.Description
                Valid       = $true
                Error       = $null
                RuleCount   = $profile.EnabledRuleCount
                IsBase      = $isBase
                IsDerived   = -not $isBase
                Extends     = $profile.Extends
                BaseRuleCount = $profile.BaseRuleCount
                OwnRuleCount  = $profile.OwnRuleCount
                Profile     = $profile
            })
        } catch {
            $result.Add([pscustomobject]@{
                Path        = $file
                FileName    = $fileName
                DisplayName = "$display (ошибка в профиле)"
                Description = ''
                Valid       = $false
                Error       = $_.Exception.Message
                RuleCount   = 0
                IsBase      = $false
                IsDerived   = $false
                Extends     = $null
                BaseRuleCount = 0
                OwnRuleCount  = 0
                Profile     = $null
            })
        }
    }
    return @($result.ToArray() | Sort-Object -Property DisplayName)
}

# ---------------------------------------------------------------------------
#  Safe enumeration and planning
# ---------------------------------------------------------------------------

function Get-GtnhFilesUnder {
    param(
        [Parameter(Mandatory = $true)][string]$RootFull,
        [AllowEmptyString()][string]$BaseRel,
        [object[]]$IncludeRegex = @(),
        [object[]]$ExcludeRegex = @(),
        [AllowNull()]$GlobRegex = $null,
        [AllowNull()][string]$RuleId = $null,
        [hashtable]$ProgressState = $null
    )
    $rootBase = Join-GtnhFullPath -Root $RootFull -Relative $BaseRel
    $files = New-Object System.Collections.Generic.List[object]
    $issues = New-Object System.Collections.Generic.List[object]
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push('')

    while ($stack.Count -gt 0) {
        Assert-GtnhNotCancelled $ProgressState
        $dirRel = $stack.Pop()
        $dirFull = if ($dirRel -eq '') { $rootBase } else { Join-GtnhFullPath -Root $rootBase -Relative $dirRel }
        try {
            $entries = ([IO.DirectoryInfo]::new((ConvertTo-GtnhExtendedPath $dirFull))).GetFileSystemInfos()
        } catch {
            $displayPath = if ($BaseRel -eq '' -and $dirRel -eq '') { '' } elseif ($dirRel -eq '') { $BaseRel } else { "$BaseRel/$dirRel" }
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'SourceScanError' -RuleId $RuleId -Path $displayPath -Message "Не удалось прочитать папку «$displayPath»: $($_.Exception.Message)"))
            continue
        }
        $entryNumber = 0
        foreach ($entry in $entries) {
            $entryNumber++
            if (($entryNumber % 128) -eq 0) { Assert-GtnhNotCancelled $ProgressState }
            $rel = if ($dirRel -eq '') { $entry.Name } else { "$dirRel/$($entry.Name)" }
            $displayRel = if ($BaseRel -eq '') { $rel } else { "$BaseRel/$rel" }
            $attr = $entry.Attributes
            $isReparse = (($attr -band [IO.FileAttributes]::ReparsePoint) -ne 0)
            $isDir = (($attr -band [IO.FileAttributes]::Directory) -ne 0)
            if ($isReparse) {
                if (-not (Test-GtnhAnyRegex -Value $rel -Regexes $ExcludeRegex)) {
                    $issues.Add((New-GtnhIssue -Severity Warning -Kind 'SkippedSourceLink' -RuleId $RuleId -Path $displayRel -Message "Ссылка или точка соединения пропущена (не поддерживается): $displayRel"))
                }
                continue
            }
            if ($isDir) {
                $stack.Push($rel)
                continue
            }
            if ($null -ne $GlobRegex -and -not $GlobRegex.IsMatch($rel)) { continue }
            if (@($IncludeRegex).Count -gt 0 -and -not (Test-GtnhAnyRegex -Value $rel -Regexes $IncludeRegex)) { continue }
            if (Test-GtnhAnyRegex -Value $rel -Regexes $ExcludeRegex) { continue }
            $instanceRel = if ($BaseRel -eq '') { $rel } else { "$BaseRel/$rel" }
            $files.Add([pscustomobject]@{
                Rel      = $rel
                Full     = (Join-GtnhFullPath -Root $RootFull -Relative $instanceRel)
                Size     = [long]$entry.Length
                MTimeUtc = $entry.LastWriteTimeUtc.ToString('o')
            })
        }
        Set-GtnhProgress -ProgressState $ProgressState -Phase 'scan' -Detail "Сканирование: найдено файлов — $($files.Count)" -Done $files.Count -Total 0 -Determinate $false
    }
    return [pscustomobject]@{
        Files  = @($files.ToArray() | Sort-Object -Property Rel)
        Issues = @($issues.ToArray())
    }
}

function Get-GtnhTargetParentConflict {
    param(
        [Parameter(Mandatory = $true)][string]$TargetRoot,
        [Parameter(Mandatory = $true)][string]$DestRel,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Cache
    )
    $lastSlash = $DestRel.LastIndexOf('/')
    if ($lastSlash -lt 0) { return $null }
    $parentRel = $DestRel.Substring(0, $lastSlash)
    if ($Cache.ContainsKey($parentRel)) {
        $cached = [string]$Cache[$parentRel]
        if ([string]::IsNullOrEmpty($cached)) { return $null }
        return $cached
    }
    $prefix = ''
    foreach ($segment in @($parentRel -split '/')) {
        $prefix = if ($prefix -eq '') { $segment } else { "$prefix/$segment" }
        $kind = Get-GtnhPathKind (Join-GtnhFullPath -Root $TargetRoot -Relative $prefix)
        if ($kind -eq 'File' -or $kind -eq 'ReparseFile') {
            $message = "Родительский путь назначения является файлом: $prefix"
            $Cache[$parentRel] = $message
            return $message
        }
        if ($kind -eq 'ReparseDirectory') {
            $message = "Родительский путь назначения является ссылкой или точкой соединения: $prefix"
            $Cache[$parentRel] = $message
            return $message
        }
    }
    $Cache[$parentRel] = ''
    return $null
}

function New-GtnhPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$SourceRoot,
        [Parameter(Mandatory = $true)][string]$TargetRoot,
        [Parameter(Mandatory = $true)][string]$ProfilePath,
        [hashtable]$ProgressState = $null
    )

    Set-GtnhProgress -ProgressState $ProgressState -Phase 'scan' -Detail 'Проверка папок инстансов…' -Determinate $false
    $source = ConvertTo-GtnhFullPath $SourceRoot
    $target = ConvertTo-GtnhFullPath $TargetRoot
    $profile = Read-GtnhProfile -Path $ProfilePath
    $rulesToRun = @($profile.Rules | Where-Object { $_.Enabled })

    if ((Get-GtnhPathKind $source) -ne 'Directory') {
        throw "Исходный инстанс не найден или не является обычной папкой: $source"
    }
    $targetKind = Get-GtnhPathKind $target
    if ($targetKind -ne 'Directory') {
        if ($targetKind -eq 'Missing') { throw "Целевой инстанс не найден: $target" }
        throw "Целевой инстанс не является обычной папкой: $target"
    }
    if ((Test-GtnhPathIsSameOrInside -Path $target -Parent $source) -or (Test-GtnhPathIsSameOrInside -Path $source -Parent $target)) {
        throw 'Папки инстансов не должны совпадать или вкладываться друг в друга.'
    }

    $operations = New-Object System.Collections.Generic.List[object]
    $issues = New-Object System.Collections.Generic.List[object]
    $destIndex = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $parentCache = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)

    $seenRuleIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($rule in $rulesToRun) {
        if (-not $seenRuleIds.Add($rule.Id)) {
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'DuplicateRuleId' -RuleId $rule.Id -Path '' -Message "Идентификатор правила «$($rule.Id)» повторяется в базе и уникальных правилах. Переименуйте правило."))
        }
    }

    $addMapping = {
        param(
            [object]$Rule,
            [string]$SourceRel,
            [string]$DestRel,
            [string]$SourceFull,
            [long]$SourceSize,
            [string]$SourceMTimeUtc
        )
        Assert-GtnhNotCancelled $ProgressState
        if ([string]::IsNullOrEmpty($DestRel)) {
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'DestinationMissing' -RuleId $Rule.Id -Path $SourceRel -Message "Для файла «$SourceRel» нужно указать имя целевого файла в destination."))
            return
        }
        $parentIssue = Get-GtnhTargetParentConflict -TargetRoot $target -DestRel $DestRel -Cache $parentCache
        if ($null -ne $parentIssue) {
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'TargetParentConflict' -RuleId $Rule.Id -Path $DestRel -Message "$parentIssue (правило «$($Rule.Id)»)."))
            return
        }
        $destFull = Join-GtnhFullPath -Root $target -Relative $DestRel
        $destKind = Get-GtnhPathKind $destFull
        if ($destKind -eq 'Directory' -or $destKind -eq 'ReparseDirectory') {
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'DestinationIsDirectory' -RuleId $Rule.Id -Path $DestRel -Message "На месте файла назначения «$DestRel» находится папка."))
            return
        }
        if ($destKind -eq 'ReparseFile') {
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'DestinationIsLink' -RuleId $Rule.Id -Path $DestRel -Message "Файл назначения «$DestRel» является ссылкой — такие пути не поддерживаются."))
            return
        }

        try {
            $sourceSha = Get-GtnhFileSha256 $SourceFull
        } catch {
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'SourceReadError' -RuleId $Rule.Id -Path $SourceRel -Message "Не удалось прочитать исходный файл «$SourceRel»: $($_.Exception.Message)"))
            return
        }

        $action = 'add'
        $destSha = $null
        $destSize = [long]0
        $destMTimeUtc = $null
        if ($destKind -eq 'File') {
            if ($Rule.Mode -eq 'add') {
                $action = 'skip'
            } else {
                try {
                    $destSha = Get-GtnhFileSha256 $destFull
                } catch {
                    $issues.Add((New-GtnhIssue -Severity Error -Kind 'DestinationReadError' -RuleId $Rule.Id -Path $DestRel -Message "Не удалось прочитать файл назначения «$DestRel»: $($_.Exception.Message)"))
                    return
                }
                $destInfo = [IO.FileInfo]::new((ConvertTo-GtnhExtendedPath $destFull))
                $destSize = [long]$destInfo.Length
                $destMTimeUtc = $destInfo.LastWriteTimeUtc.ToString('o')
                if ($destSha -eq $sourceSha) {
                    $action = 'unchanged'
                } else {
                    $action = 'replace'
                }
            }
        }

        if ($destIndex.ContainsKey($DestRel)) {
            $existing = $destIndex[$DestRel]
            $issues.Add((New-GtnhIssue -Severity Error -Kind 'DuplicateDestination' -RuleId $Rule.Id -Path $DestRel -Message "Назначение «$DestRel» уже используется правилом «$($existing.RuleId)» (совпадение без учёта регистра)."))
            return
        }

        $op = [pscustomobject]@{
            RuleId            = $Rule.Id
            RuleTitle         = $Rule.Title
            Origin            = [string]$Rule.Origin
            Mode              = $Rule.Mode
            Action            = $action
            ActionLabel       = (Get-GtnhActionLabel $action)
            SourceRel         = $SourceRel
            DestRel           = $DestRel
            SourceFull        = $SourceFull
            DestFull          = $destFull
            Size              = $SourceSize
            SourceMTimeUtc    = $SourceMTimeUtc
            SourceSha256      = $sourceSha
            DestBeforeSha256  = if ($action -eq 'replace') { $destSha } else { $null }
            DestAfterSha256   = if ($action -eq 'unchanged') { $destSha } else { $null }
            DestBeforeSize    = if ($action -eq 'replace') { $destSize } else { [long]0 }
            DestBeforeMTimeUtc = if ($action -eq 'replace') { $destMTimeUtc } else { $null }
        }
        $operations.Add($op)
        $destIndex.Add($DestRel, $op)
    }

    foreach ($rule in $rulesToRun) {
        Assert-GtnhNotCancelled $ProgressState
        Set-GtnhProgress -ProgressState $ProgressState -Phase 'scan' -Detail "Правило «$($rule.Title)»: сканирование…" -Determinate $false
        $includeRegex = @($rule.Include | ForEach-Object { ConvertTo-GtnhGlobRegex $_ })
        $excludeRegex = @($rule.Exclude | ForEach-Object { ConvertTo-GtnhGlobRegex $_ })
        $wildIndex = $rule.Source.IndexOfAny([char[]]@('*', '?'))

        if ($wildIndex -ge 0) {
            $segments = @($rule.Source -split '/')
            $firstWildcard = -1
            for ($i = 0; $i -lt $segments.Count; $i++) {
                if ($segments[$i].IndexOfAny([char[]]@('*', '?')) -ge 0) { $firstWildcard = $i; break }
            }
            $baseRel = if ($firstWildcard -gt 0) { ($segments[0..($firstWildcard - 1)] -join '/') } else { '' }
            $globPattern = ($segments[$firstWildcard..($segments.Count - 1)] -join '/')
            $globRegex = ConvertTo-GtnhGlobRegex $globPattern
            $baseFull = Join-GtnhFullPath -Root $source -Relative $baseRel
            $baseKind = Get-GtnhPathKind $baseFull
            if ($baseKind -ne 'Directory') {
                $message = if ($baseKind -eq 'Missing') { "Не найдена папка «$baseRel» для шаблона «$($rule.Source)» (правило «$($rule.Id)»)." } else { "База шаблона «$($rule.Source)» не является обычной папкой (правило «$($rule.Id)»)." }
                if ($baseKind -eq 'Missing' -and -not $rule.Required) { continue }
                $issues.Add((New-GtnhIssue -Severity Error -Kind 'MissingSource' -RuleId $rule.Id -Path $baseRel -Message $message))
                continue
            }
            $scan = Get-GtnhFilesUnder -RootFull $source -BaseRel $baseRel -IncludeRegex $includeRegex -ExcludeRegex $excludeRegex -GlobRegex $globRegex -RuleId $rule.Id -ProgressState $ProgressState
            foreach ($issue in @($scan.Issues)) { $issues.Add($issue) }
            if (@($scan.Files).Count -eq 0) {
                $message = "По шаблону «$($rule.Source)» не найдено ни одного файла (правило «$($rule.Id)»)."
                if ($rule.Required) { $issues.Add((New-GtnhIssue -Severity Error -Kind 'EmptyGlob' -RuleId $rule.Id -Path $rule.Source -Message $message)) }
                continue
            }
            foreach ($file in @($scan.Files)) {
                $sourceRel = if ($baseRel -eq '') { $file.Rel } else { "$baseRel/$($file.Rel)" }
                $destRel = if ($rule.Destination -eq '') { $file.Rel } else { "$($rule.Destination)/$($file.Rel)" }
                & $addMapping $rule $sourceRel $destRel $file.Full ([long]$file.Size) $file.MTimeUtc
            }
        } else {
            $sourceFull = Join-GtnhFullPath -Root $source -Relative $rule.Source
            $sourceKind = Get-GtnhPathKind $sourceFull
            if ($sourceKind -eq 'Missing') {
                $message = "Источник «$($rule.Source)» не найден (правило «$($rule.Id)»)."
                if ($rule.Required) { $issues.Add((New-GtnhIssue -Severity Error -Kind 'MissingSource' -RuleId $rule.Id -Path $rule.Source -Message $message)) }
                continue
            }
            if ($sourceKind -eq 'ReparseFile' -or $sourceKind -eq 'ReparseDirectory') {
                $issues.Add((New-GtnhIssue -Severity Error -Kind 'SourceIsLink' -RuleId $rule.Id -Path $rule.Source -Message "Источник «$($rule.Source)» является ссылкой или точкой соединения — это не поддерживается."))
                continue
            }
            if ($sourceKind -eq 'File') {
                $sourceInfo = [IO.FileInfo]::new((ConvertTo-GtnhExtendedPath $sourceFull))
                & $addMapping $rule $rule.Source $rule.Destination $sourceFull ([long]$sourceInfo.Length) $sourceInfo.LastWriteTimeUtc.ToString('o')
            } else {
                $scan = Get-GtnhFilesUnder -RootFull $source -BaseRel $rule.Source -IncludeRegex $includeRegex -ExcludeRegex $excludeRegex -GlobRegex $null -RuleId $rule.Id -ProgressState $ProgressState
                foreach ($issue in @($scan.Issues)) { $issues.Add($issue) }
                if (@($scan.Files).Count -eq 0) {
                    if ($rule.Required) { $issues.Add((New-GtnhIssue -Severity Error -Kind 'DirectoryNoMatches' -RuleId $rule.Id -Path $rule.Source -Message "Обязательное правило «$($rule.Id)» не выбрало ни одного файла в папке «$($rule.Source)».")) }
                    continue
                }
                foreach ($file in @($scan.Files)) {
                    $sourceRel = if ($rule.Source -eq '') { $file.Rel } else { "$($rule.Source)/$($file.Rel)" }
                    $destRel = if ($rule.Destination -eq '') { $file.Rel } else { "$($rule.Destination)/$($file.Rel)" }
                    & $addMapping $rule $sourceRel $destRel $file.Full ([long]$file.Size) $file.MTimeUtc
                }
            }
        }
    }

    # A destination cannot be both a file and a parent directory.
    $prefixIssues = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($op in @($operations.ToArray())) {
        $segments = @($op.DestRel -split '/')
        for ($i = 0; $i -lt ($segments.Count - 1); $i++) {
            $prefix = ($segments[0..$i] -join '/')
            if ($destIndex.ContainsKey($prefix)) {
                if ($prefixIssues.Add("$prefix|$($op.DestRel)")) {
                    $issues.Add((New-GtnhIssue -Severity Error -Kind 'DestinationPrefixConflict' -RuleId $op.RuleId -Path $op.DestRel -Message "Путь «$($op.DestRel)» вложен в «$prefix», который по другому правилу должен стать файлом."))
                }
            }
        }
    }

    $opArray = @($operations.ToArray())
    $issueArray = @($issues.ToArray())
    $errorCount = @($issueArray | Where-Object { $_.Severity -eq 'Error' }).Count
    $warningCount = $issueArray.Count - $errorCount
    $toAdd = 0
    $toReplace = 0
    $toSkip = 0
    $unchanged = 0
    $bytesToCopy = [long]0
    $bytesToBackup = [long]0
    $opsByRule = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($op in $opArray) {
        switch ($op.Action) {
            'add'       { $toAdd++ }
            'replace'   { $toReplace++ }
            'skip'      { $toSkip++ }
            'unchanged' { $unchanged++ }
        }
        if ($op.Action -eq 'add' -or $op.Action -eq 'replace') { $bytesToCopy += [long]$op.Size }
        if ($op.Action -eq 'replace') { $bytesToBackup += [long]$op.DestBeforeSize }
        if (-not $opsByRule.ContainsKey([string]$op.RuleId)) {
            $opsByRule[[string]$op.RuleId] = New-Object System.Collections.Generic.List[object]
        }
        $opsByRule[[string]$op.RuleId].Add($op)
    }
    $issuesByRule = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($issue in $issueArray) {
        if ([string]::IsNullOrWhiteSpace([string]$issue.RuleId)) { continue }
        if (-not $issuesByRule.ContainsKey([string]$issue.RuleId)) {
            $issuesByRule[[string]$issue.RuleId] = New-Object System.Collections.Generic.List[object]
        }
        $issuesByRule[[string]$issue.RuleId].Add($issue)
    }

    $ruleResults = New-Object System.Collections.Generic.List[object]
    $ruleCountAdd = 0
    $ruleCountReplace = 0
    $ruleCountSkip = 0
    $ruleCountUnchanged = 0
    $ruleErrorCount = 0
    foreach ($rule in $rulesToRun) {
        $ruleOps = $null
        if ($opsByRule.ContainsKey([string]$rule.Id)) { $ruleOps = $opsByRule[[string]$rule.Id] }
        $ruleIssues = $null
        if ($issuesByRule.ContainsKey([string]$rule.Id)) { $ruleIssues = $issuesByRule[[string]$rule.Id] }
        $ruleAdd = 0
        $ruleReplace = 0
        $ruleSkip = 0
        $ruleUnchanged = 0
        $ruleErrors = 0
        $ruleWarnings = 0
        $ruleBytesToCopy = [long]0
        $ruleBytesToBackup = [long]0
        $ruleOperationCount = 0
        if ($null -ne $ruleOps) {
            $ruleOperationCount = $ruleOps.Count
            foreach ($ruleOp in $ruleOps) {
                switch ($ruleOp.Action) {
                    'add'       { $ruleAdd++ }
                    'replace'   { $ruleReplace++ }
                    'skip'      { $ruleSkip++ }
                    'unchanged' { $ruleUnchanged++ }
                }
                if ($ruleOp.Action -eq 'add' -or $ruleOp.Action -eq 'replace') { $ruleBytesToCopy += [long]$ruleOp.Size }
                if ($ruleOp.Action -eq 'replace') { $ruleBytesToBackup += [long]$ruleOp.DestBeforeSize }
            }
        }
        if ($null -ne $ruleIssues) {
            foreach ($ruleIssue in $ruleIssues) {
                if ($ruleIssue.Severity -eq 'Error') { $ruleErrors++ } else { $ruleWarnings++ }
            }
        }

        if ($ruleErrors -gt 0) { $ruleAction = 'error' }
        elseif ($ruleReplace -gt 0) { $ruleAction = 'replace' }
        elseif ($ruleAdd -gt 0) { $ruleAction = 'add' }
        elseif ($ruleOperationCount -eq 0) { $ruleAction = 'skip' }
        elseif ($ruleUnchanged -gt 0) { $ruleAction = 'unchanged' }
        else { $ruleAction = 'skip' }

        switch ($ruleAction) {
            'add'       { $ruleCountAdd++ }
            'replace'   { $ruleCountReplace++ }
            'unchanged' { $ruleCountUnchanged++ }
            'skip'      { $ruleCountSkip++ }
            'error'     { $ruleErrorCount++ }
        }
        $ruleResults.Add([pscustomobject]@{
            RuleId          = [string]$rule.Id
            RuleTitle       = [string]$rule.Title
            Origin          = [string]$rule.Origin
            Mode            = [string]$rule.Mode
            Source          = [string]$rule.Source
            Destination     = [string]$rule.Destination
            Action          = $ruleAction
            ActionLabel     = Get-GtnhRuleResultLabel -Action $ruleAction -AddCount $ruleAdd
            FileCount       = $ruleOperationCount
            CountAdd        = $ruleAdd
            CountReplace    = $ruleReplace
            CountSkip       = $ruleSkip
            CountUnchanged  = $ruleUnchanged
            ErrorCount      = $ruleErrors
            WarningCount    = $ruleWarnings
            BytesToCopy     = $ruleBytesToCopy
            BytesToBackup   = $ruleBytesToBackup
        })
    }
    $ruleResultArray = @($ruleResults.ToArray())

    $plan = [pscustomobject]@{
        SchemaVersion    = 1
        ToolVersion      = $script:ToolVersion
        CreatedAtUtc     = [DateTime]::UtcNow.ToString('o')
        SourceRoot       = $source
        TargetRoot       = $target
        ProfilePath      = $profile.SourcePath
        ProfileName      = $profile.Name
        ProfileDescription = $profile.Description
        Extends          = $profile.Extends
        ProfileRuleCount = [int]$profile.EnabledRuleCount
        BaseRuleCount    = [int]$profile.BaseRuleCount
        CustomRuleCount  = if ([string]::IsNullOrWhiteSpace([string]$profile.Extends)) { 0 } else { [int]$profile.OwnRuleCount }
        Rules            = @($profile.Rules)
        Operations       = $opArray
        Issues           = $issueArray
        HasErrors        = ($errorCount -gt 0)
        ErrorCount       = $errorCount
        WarningCount     = $warningCount
        ExecutableCount  = $toAdd + $toReplace
        CountAdd         = $toAdd
        CountReplace     = $toReplace
        CountSkip        = $toSkip
        CountUnchanged   = $unchanged
        RuleResults      = $ruleResultArray
        RuleCountAdd     = $ruleCountAdd
        RuleCountReplace = $ruleCountReplace
        RuleCountSkip    = $ruleCountSkip
        RuleCountUnchanged = $ruleCountUnchanged
        RuleErrorCount   = $ruleErrorCount
        ExecutableRuleCount = $ruleCountAdd + $ruleCountReplace
        BytesToCopy      = $bytesToCopy
        BytesToBackup    = $bytesToBackup
    }
    Set-GtnhProgress -ProgressState $ProgressState -Phase 'done' -Detail 'План готов.' -Done $opArray.Count -Total $opArray.Count -Determinate $true
    return $plan
}

# ---------------------------------------------------------------------------
#  Backup journal, manifests, history
# ---------------------------------------------------------------------------

function Write-GtnhJsonFile {
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)]$Object)
    $json = $Object | ConvertTo-Json -Depth 14
    [IO.File]::WriteAllText((ConvertTo-GtnhExtendedPath $Path), $json, $script:Utf8NoBom)
}

function Read-GtnhJsonFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    $ext = ConvertTo-GtnhExtendedPath $Path
    if (-not [IO.File]::Exists($ext)) { throw "Файл не найден: $Path" }
    $text = [IO.File]::ReadAllText($ext, [Text.Encoding]::UTF8)
    return ($text | ConvertFrom-Json)
}

function Add-GtnhJournalEvent {
    param([Parameter(Mandatory = $true)][string]$JournalPath, [Parameter(Mandatory = $true)]$Event)
    $line = ($Event | ConvertTo-Json -Compress -Depth 8) + "`n"
    [IO.File]::AppendAllText((ConvertTo-GtnhExtendedPath $JournalPath), $line, $script:Utf8NoBom)
}

function Read-GtnhJournalEvents {
    param([Parameter(Mandatory = $true)][string]$JournalPath)
    $ext = ConvertTo-GtnhExtendedPath $JournalPath
    $events = New-Object System.Collections.Generic.List[object]
    if (-not [IO.File]::Exists($ext)) { return @() }
    $lines = [IO.File]::ReadAllLines($ext, [Text.Encoding]::UTF8)
    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { $events.Add(($line | ConvertFrom-Json)) } catch { throw "Повреждён журнал резервной копии: $JournalPath" }
    }
    return @($events.ToArray())
}

function Save-GtnhManifest {
    param(
        [Parameter(Mandatory = $true)]$Manifest,
        [Parameter(Mandatory = $true)][string]$ManifestPath
    )
    $Manifest.operations = @($Manifest.operations)
    $Manifest.createdDirectories = @($Manifest.createdDirectories)
    $Manifest.updatedAtUtc = [DateTime]::UtcNow.ToString('o')
    Write-GtnhJsonFile -Path $ManifestPath -Object $Manifest
}

function Read-GtnhManifestByRun {
    param([Parameter(Mandatory = $true)][string]$RunDirectory)
    $manifestPath = Join-GtnhFullPath -Root $RunDirectory -Relative 'manifest.json'
    $manifest = Read-GtnhJsonFile -Path $manifestPath
    $manifest.operations = @($manifest.operations)
    $manifest.createdDirectories = @($manifest.createdDirectories)
    return $manifest
}

function Get-GtnhStatusLabel {
    param([string]$Status)
    switch ($Status) {
        'applying'        { return 'Выполняется или прервана' }
        'completed'       { return 'Завершена' }
        'rolling-back'    { return 'Откат выполняется или прерван' }
        'rolled-back'     { return 'Откатана' }
        'rollback-failed' { return 'Ошибка отката' }
        default           { return $Status }
    }
}

function Get-GtnhHistory {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$BackupRoot)
    $root = ConvertTo-GtnhFullPath $BackupRoot
    $extRoot = ConvertTo-GtnhExtendedPath $root
    if (-not [IO.Directory]::Exists($extRoot)) { return @() }
    $result = New-Object System.Collections.Generic.List[object]
    $dirs = [IO.Directory]::GetDirectories($extRoot)
    foreach ($dir in $dirs) {
        $runName = [IO.Path]::GetFileName($dir)
        $runDirectory = Join-GtnhFullPath -Root $root -Relative $runName
        $manifestPath = Join-GtnhFullPath -Root $runDirectory -Relative 'manifest.json'
        if (-not [IO.File]::Exists((ConvertTo-GtnhExtendedPath $manifestPath))) { continue }
        try {
            $m = Read-GtnhJsonFile -Path $manifestPath
            $m.operations = @($m.operations)
            $m.createdDirectories = @($m.createdDirectories)
            $isActive = @('applying', 'completed', 'rolling-back', 'rollback-failed') -contains [string]$m.status
            Add-Member -InputObject $m -MemberType NoteProperty -Name 'RunDirectory' -Value $runDirectory -Force
            Add-Member -InputObject $m -MemberType NoteProperty -Name 'IsActive' -Value $isActive -Force
            Add-Member -InputObject $m -MemberType NoteProperty -Name 'StatusLabel' -Value (Get-GtnhStatusLabel ([string]$m.status)) -Force
            $result.Add($m)
        } catch {
            # A manually damaged folder must not hide valid runs or be rolled back by guesswork.
            continue
        }
    }
    $sorted = @($result.ToArray() | Sort-Object -Property @{Expression = { $_.createdAtUtc }; Descending = $true }, @{Expression = { $_.runId }; Descending = $true })
    return $sorted
}

function Get-GtnhLatestActiveRun {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$BackupRoot,
        [Parameter(Mandatory = $true)][string]$TargetRoot
    )
    $target = ConvertTo-GtnhFullPath $TargetRoot
    foreach ($run in @(Get-GtnhHistory -BackupRoot $BackupRoot)) {
        if ($run.IsActive -and [string]::Equals([string]$run.targetRoot, $target, [StringComparison]::OrdinalIgnoreCase)) {
            return $run
        }
    }
    return $null
}

function Get-GtnhJournalState {
    param(
        [Parameter(Mandatory = $true)][string]$JournalPath,
        [object[]]$Operations = @()
    )
    $touched = New-Object 'System.Collections.Generic.HashSet[int]'
    $rolledBack = New-Object 'System.Collections.Generic.HashSet[int]'
    $mkdirs = New-Object System.Collections.Generic.List[string]
    foreach ($op in @($Operations)) {
        if ($op.status -eq 'done') { [void]$touched.Add([int]$op.index) }
    }
    foreach ($ev in @(Read-GtnhJournalEvents -JournalPath $JournalPath)) {
        $name = [string]$ev.event
        if ($name -eq 'mkdir') {
            $mkdirs.Add([string]$ev.path)
            continue
        }
        $opProp = $ev.PSObject.Properties['op']
        if ($null -eq $opProp) { continue }
        $index = [int]$opProp.Value
        if ($name -eq 'begin-copy') { [void]$touched.Add($index) }
        elseif ($name -eq 'rollback-done') { [void]$rolledBack.Add($index) }
    }
    return [pscustomobject]@{
        Touched    = @($touched)
        RolledBack = @($rolledBack)
        CreatedDirs = @($mkdirs.ToArray())
    }
}

function Copy-GtnhFileForce {
    param(
        [Parameter(Mandatory = $true)][string]$SourceFull,
        [Parameter(Mandatory = $true)][string]$DestFull
    )
    $src = ConvertTo-GtnhExtendedPath $SourceFull
    $dst = ConvertTo-GtnhExtendedPath $DestFull
    $clearedReadOnly = $false
    $oldAttributes = $null
    if ([IO.File]::Exists($dst)) {
        $oldAttributes = [IO.File]::GetAttributes($dst)
        if (($oldAttributes -band [IO.FileAttributes]::ReadOnly) -ne 0) {
            [IO.File]::SetAttributes($dst, [IO.FileAttributes]($oldAttributes -band (-bnot [IO.FileAttributes]::ReadOnly)))
            $clearedReadOnly = $true
        }
    }
    try {
        [IO.File]::Copy($src, $dst, $true)
    } catch {
        if ($clearedReadOnly -and [IO.File]::Exists($dst)) {
            try { [IO.File]::SetAttributes($dst, $oldAttributes) } catch { }
        }
        $inner = $_.Exception.InnerException
        if ($null -ne $inner -and -not [string]::IsNullOrWhiteSpace($inner.Message)) { throw $inner.Message }
        throw
    }
}

function Remove-GtnhFileForce {
    param([Parameter(Mandatory = $true)][string]$FullPath)
    $ext = ConvertTo-GtnhExtendedPath $FullPath
    if (-not [IO.File]::Exists($ext)) { return }
    $attr = [IO.File]::GetAttributes($ext)
    if (($attr -band [IO.FileAttributes]::ReadOnly) -ne 0) {
        $newAttr = [IO.FileAttributes]($attr -band (-bnot [IO.FileAttributes]::ReadOnly))
        [IO.File]::SetAttributes($ext, $newAttr)
    }
    [IO.File]::Delete($ext)
}

function Ensure-GtnhDestinationDirectory {
    param(
        [Parameter(Mandatory = $true)][string]$TargetRoot,
        [Parameter(Mandatory = $true)][string]$DestRel,
        [Parameter(Mandatory = $true)][string]$JournalPath
    )
    $created = New-Object System.Collections.Generic.List[string]
    $segments = @($DestRel -split '/')
    for ($i = 0; $i -lt ($segments.Count - 1); $i++) {
        $rel = ($segments[0..$i] -join '/')
        $full = Join-GtnhFullPath -Root $TargetRoot -Relative $rel
        $kind = Get-GtnhPathKind $full
        if ($kind -eq 'Directory') { continue }
        if ($kind -eq 'Missing') {
            [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $full))
            Add-GtnhJournalEvent -JournalPath $JournalPath -Event ([pscustomobject]@{ event = 'mkdir'; time = [DateTime]::UtcNow.ToString('o'); path = $rel })
            $created.Add($rel)
            continue
        }
        if ($kind -eq 'File' -or $kind -eq 'ReparseFile') { throw "Не удалось создать папку: путь «$rel» занят файлом." }
        if ($kind -eq 'ReparseDirectory') { throw "Не удалось создать папку: «$rel» является ссылкой или точкой соединения." }
        throw "Не удалось создать папку назначения: $rel"
    }
    return @($created.ToArray())
}

function Get-GtnhFreeSpace {
    param([Parameter(Mandatory = $true)][string]$FullPath)
    try {
        $root = [IO.Path]::GetPathRoot($FullPath)
        if (-not $root) { return $null }
        $drive = New-Object IO.DriveInfo($root)
        return [long]$drive.AvailableFreeSpace
    } catch { return $null }
}

function Assert-GtnhBackupRootDisjoint {
    param(
        [Parameter(Mandatory = $true)][string]$BackupRoot,
        [Parameter(Mandatory = $true)][string]$SourceRoot,
        [Parameter(Mandatory = $true)][string]$TargetRoot
    )
    foreach ($root in @($SourceRoot, $TargetRoot)) {
        if ((Test-GtnhPathIsSameOrInside -Path $BackupRoot -Parent $root) -or (Test-GtnhPathIsSameOrInside -Path $root -Parent $BackupRoot)) {
            throw "Папка резервных копий не должна совпадать с инстансом, находиться внутри него или содержать его: $BackupRoot"
        }
    }
}

# ---------------------------------------------------------------------------
#  Apply with backup, journal and automatic rollback on failure
# ---------------------------------------------------------------------------

function Invoke-GtnhMigration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][string]$BackupRoot,
        [hashtable]$ProgressState = $null
    )

    $source = [string]$Plan.SourceRoot
    $target = [string]$Plan.TargetRoot
    $backupRootFull = ConvertTo-GtnhFullPath $BackupRoot
    $operations = @($Plan.Operations)
    $executable = @($operations | Where-Object { $_.Action -eq 'add' -or $_.Action -eq 'replace' })

    if ($Plan.HasErrors) {
        $firstErrors = @($Plan.Issues | Where-Object { $_.Severity -eq 'Error' } | Select-Object -First 3 | ForEach-Object { $_.Message })
        throw ("План содержит ошибки ({0}). Исправьте их и постройте план заново. {1}" -f $Plan.ErrorCount, ($firstErrors -join ' '))
    }
    if ($executable.Count -eq 0) {
        return [pscustomobject]@{
            NoChanges     = $true
            RunDirectory  = $null
            Added         = 0
            Replaced      = 0
            RulesChanged  = 0
            RulesAdded    = 0
            RulesReplaced = 0
            BytesCopied   = [long]0
            Message       = 'Изменений нет: добавлять или заменять нечего.'
        }
    }
    if ((Get-GtnhPathKind $source) -ne 'Directory') { throw "Исходный инстанс больше не доступен: $source" }
    if ((Get-GtnhPathKind $target) -ne 'Directory') { throw "Целевой инстанс больше не доступен: $target" }
    Assert-GtnhBackupRootDisjoint -BackupRoot $backupRootFull -SourceRoot $source -TargetRoot $target

    # Re-check the complete preview snapshot before creating a backup or writing anything.
    $stale = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $executable.Count; $i++) {
        $op = $executable[$i]
        Set-GtnhProgress -ProgressState $ProgressState -Phase 'preflight' -Detail "Проверка плана: $($i + 1) из $($executable.Count)" -Done $i -Total $executable.Count -Determinate $true
        $sourceFull = Join-GtnhFullPath -Root $source -Relative ([string]$op.SourceRel)
        if ((Get-GtnhPathKind $sourceFull) -ne 'File') {
            $stale.Add("Исходный файл исчез: $($op.SourceRel)")
            continue
        }
        try {
            $sourceHash = Get-GtnhFileSha256 $sourceFull
            if ($sourceHash -ne $op.SourceSha256) { $stale.Add("Изменён исходный файл: $($op.SourceRel)") }
        } catch { $stale.Add("Не удалось прочитать источник «$($op.SourceRel)»: $($_.Exception.Message)") }

        $targetFull = Join-GtnhFullPath -Root $target -Relative ([string]$op.DestRel)
        $targetKind = Get-GtnhPathKind $targetFull
        if ($op.Action -eq 'add') {
            if ($targetKind -ne 'Missing') { $stale.Add("Файл назначения появился после предпросмотра: $($op.DestRel)") }
        } else {
            if ($targetKind -ne 'File') {
                $stale.Add("Файл назначения изменился после предпросмотра: $($op.DestRel)")
            } else {
                try {
                    $targetHash = Get-GtnhFileSha256 $targetFull
                    if ($targetHash -ne $op.DestBeforeSha256) { $stale.Add("Изменён файл назначения: $($op.DestRel)") }
                } catch { $stale.Add("Не удалось прочитать назначение «$($op.DestRel)»: $($_.Exception.Message)") }
            }
        }
    }
    if ($stale.Count -gt 0) {
        $shown = @($stale | Select-Object -First 5)
        if ($stale.Count -gt 5) { $shown += "…и ещё $($stale.Count - 5)" }
        throw ("План устарел — файлы изменились после предпросмотра. Постройте план заново и ничего не было записано.`n - " + ($shown -join "`n - "))
    }

    # Free-space estimate: both old copies and new copies must fit.
    $freeTarget = Get-GtnhFreeSpace $target
    $freeBackup = Get-GtnhFreeSpace $backupRootFull
    if ($null -ne $freeTarget -and $null -ne $freeBackup) {
        $targetDrive = [IO.Path]::GetPathRoot($target)
        $backupDrive = [IO.Path]::GetPathRoot($backupRootFull)
        if ([string]::Equals($targetDrive, $backupDrive, [StringComparison]::OrdinalIgnoreCase)) {
            $required = [long]$Plan.BytesToBackup + [long]$Plan.BytesToCopy
            if ($freeTarget -lt $required) {
                throw ("Недостаточно свободного места на диске {0}: нужно не менее {1}, доступно {2}." -f $targetDrive, (Format-GtnhSize $required), (Format-GtnhSize $freeTarget))
            }
        } else {
            if ($freeTarget -lt [long]$Plan.BytesToCopy) {
                throw ("Недостаточно свободного места на диске {0}: нужно не менее {1}, доступно {2}." -f $targetDrive, (Format-GtnhSize ([long]$Plan.BytesToCopy)), (Format-GtnhSize $freeTarget))
            }
            if ($freeBackup -lt [long]$Plan.BytesToBackup) {
                throw ("Недостаточно свободного места для резервных копий на диске {0}: нужно не менее {1}, доступно {2}." -f $backupDrive, (Format-GtnhSize ([long]$Plan.BytesToBackup)), (Format-GtnhSize $freeBackup))
            }
        }
    }

    Set-GtnhProgress -ProgressState $ProgressState -Phase 'backup' -Detail 'Подготовка резервной копии…' -Determinate $false
    try {
        [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $backupRootFull))
    } catch {
        throw "Не удалось создать папку резервных копий «$backupRootFull»: $($_.Exception.Message) Выберите другую папку резервных копий (параметр -BackupRoot или переменная GTNH_MIGRATOR_BACKUP_ROOT)."
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    do {
        $runId = "$stamp-" + ([Guid]::NewGuid().ToString('N')).Substring(0, 4)
        $runDir = Join-GtnhFullPath -Root $backupRootFull -Relative $runId
    } while ([IO.Directory]::Exists((ConvertTo-GtnhExtendedPath $runDir)))
    [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $runDir))
    $manifestPath = Join-GtnhFullPath -Root $runDir -Relative 'manifest.json'
    $journalPath = Join-GtnhFullPath -Root $runDir -Relative 'journal.ndjson'
    [IO.File]::WriteAllText((ConvertTo-GtnhExtendedPath $journalPath), '', $script:Utf8NoBom)

    $manifestOps = New-Object System.Collections.Generic.List[object]
    $index = 0
    foreach ($op in $executable) {
        $backupRel = if ($op.Action -eq 'replace') { 'payload/' + [string]$op.DestRel } else { $null }
        $manifestOps.Add([pscustomobject]@{
            index            = $index
            ruleId           = [string]$op.RuleId
            ruleTitle        = [string]$op.RuleTitle
            ruleOrigin       = [string]$op.Origin
            action           = [string]$op.Action
            sourceRel        = [string]$op.SourceRel
            destRel          = [string]$op.DestRel
            sourceSha256     = [string]$op.SourceSha256
            sourceSize       = [long]$op.Size
            sourceMTimeUtc   = [string]$op.SourceMTimeUtc
            beforeSha256     = if ($op.Action -eq 'replace') { [string]$op.DestBeforeSha256 } else { $null }
            beforeSize       = if ($op.Action -eq 'replace') { [long]$op.DestBeforeSize } else { [long]0 }
            beforeMTimeUtc   = if ($op.Action -eq 'replace') { [string]$op.DestBeforeMTimeUtc } else { $null }
            backupRel        = $backupRel
            afterSha256      = $null
            status           = 'pending'
            appliedAtUtc     = $null
            rolledBackAtUtc  = $null
        })
        $index++
    }
    $now = [DateTime]::UtcNow.ToString('o')
    $manifest = [pscustomobject]@{
        schemaVersion     = 1
        toolVersion       = $script:ToolVersion
        runId             = $runId
        status            = 'applying'
        createdAtUtc      = $now
        updatedAtUtc      = $now
        finishedAtUtc     = $null
        sourceRoot        = $source
        targetRoot        = $target
        profilePath       = [string]$Plan.ProfilePath
        profileName       = [string]$Plan.ProfileName
        profileExtends    = [string]$Plan.Extends
        planCreatedAtUtc  = [string]$Plan.CreatedAtUtc
        operations        = @($manifestOps.ToArray())
        createdDirectories = @()
        summary           = [pscustomobject]@{
            executable = $executable.Count
            add        = [int]$Plan.CountAdd
            replace    = [int]$Plan.CountReplace
            baseRules  = [int]$Plan.BaseRuleCount
            customRules = [int]$Plan.CustomRuleCount
            bytesToCopy = [long]$Plan.BytesToCopy
            bytesToBackup = [long]$Plan.BytesToBackup
        }
        error             = $null
        rollback          = $null
        rollbackError     = $null
    }
    Save-GtnhManifest -Manifest $manifest -ManifestPath $manifestPath

    try {
        $allCreated = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $manifestOps.Count; $i++) {
            $op = $manifestOps[$i]
            Set-GtnhProgress -ProgressState $ProgressState -Phase 'apply' -Detail "Перенос по правилу: $($op.ruleTitle)…" -Done $i -Total $manifestOps.Count -Determinate $true
            $sourceFull = Join-GtnhFullPath -Root $source -Relative ([string]$op.sourceRel)
            $targetFull = Join-GtnhFullPath -Root $target -Relative ([string]$op.destRel)

            if ($op.action -eq 'replace') {
                $backupFull = Join-GtnhFullPath -Root $runDir -Relative ([string]$op.backupRel)
                $backupParent = [IO.Path]::GetDirectoryName($backupFull)
                [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $backupParent))
                Copy-GtnhFileForce -SourceFull $targetFull -DestFull $backupFull
                $backupHash = Get-GtnhFileSha256 $backupFull
                if ($backupHash -ne $op.beforeSha256) {
                    throw "Файл назначения изменился во время создания резервной копии: $($op.destRel)"
                }
                Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'backup'; time = [DateTime]::UtcNow.ToString('o'); op = $i; sha256 = $backupHash })
            }

            Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'begin-copy'; time = [DateTime]::UtcNow.ToString('o'); op = $i })
            $created = @(Ensure-GtnhDestinationDirectory -TargetRoot $target -DestRel ([string]$op.destRel) -JournalPath $journalPath)
            foreach ($dir in $created) { $allCreated.Add([string]$dir) }
            Copy-GtnhFileForce -SourceFull $sourceFull -DestFull $targetFull
            $afterHash = Get-GtnhFileSha256 $targetFull
            if ($afterHash -ne $op.sourceSha256) {
                throw "Содержимое после копирования не совпало с ожидаемым (источник изменился?): $($op.sourceRel)"
            }
            $op.afterSha256 = $afterHash
            $op.status = 'done'
            $op.appliedAtUtc = [DateTime]::UtcNow.ToString('o')
            Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'done'; time = $op.appliedAtUtc; op = $i; sha256 = $afterHash })
        }
        $manifest.createdDirectories = @($allCreated.ToArray())
        $manifest.status = 'completed'
        $manifest.finishedAtUtc = [DateTime]::UtcNow.ToString('o')
        Save-GtnhManifest -Manifest $manifest -ManifestPath $manifestPath
        Set-GtnhProgress -ProgressState $ProgressState -Phase 'done' -Detail 'Миграция завершена.' -Done $manifestOps.Count -Total $manifestOps.Count -Determinate $true
        $copied = [long]0
        foreach ($op in $manifestOps) { $copied += [long]$op.sourceSize }
        return [pscustomobject]@{
            NoChanges    = $false
            RunDirectory = $runDir
            Added        = [int]$Plan.CountAdd
            Replaced     = [int]$Plan.CountReplace
            RulesChanged = [int]$Plan.ExecutableRuleCount
            RulesAdded   = [int]$Plan.RuleCountAdd
            RulesReplaced = [int]$Plan.RuleCountReplace
            BytesCopied  = $copied
            Message      = 'Миграция завершена.'
        }
    } catch {
        $failure = $_
        $failureMessage = [string]$failure.Exception.Message
        try {
            $failedManifest = Read-GtnhManifestByRun -RunDirectory $runDir
            $failedManifest.error = $failureMessage
            Save-GtnhManifest -Manifest $failedManifest -ManifestPath $manifestPath
        } catch { }
        $rollbackError = $null
        try {
            [void](Invoke-GtnhRollbackInternal -RunDirectory $runDir -Mode Auto -ProgressState $ProgressState)
        } catch {
            $rollbackError = [string]$_.Exception.Message
        }
        if ($null -ne $rollbackError) {
            throw "Ошибка миграции: $failureMessage`nАвтоматически откатить изменения не удалось: $rollbackError`nРезервная копия сохранена: $runDir"
        }
        throw "Ошибка миграции: $failureMessage`nВсе применённые изменения автоматически отменены. Резервная копия: $runDir"
    }
}

# ---------------------------------------------------------------------------
#  Rollback
# ---------------------------------------------------------------------------

function Invoke-GtnhRollbackInternal {
    param(
        [Parameter(Mandatory = $true)][string]$RunDirectory,
        [ValidateSet('Auto', 'Manual')][string]$Mode = 'Manual',
        [hashtable]$ProgressState = $null
    )
    $runDir = ConvertTo-GtnhFullPath $RunDirectory
    $manifestPath = Join-GtnhFullPath -Root $runDir -Relative 'manifest.json'
    $journalPath = Join-GtnhFullPath -Root $runDir -Relative 'journal.ndjson'
    $manifest = Read-GtnhManifestByRun -RunDirectory $runDir
    $operations = @($manifest.operations)
    $targetRoot = [string]$manifest.targetRoot

    if ($manifest.status -eq 'rolled-back') {
        if ($Mode -eq 'Auto') {
            return [pscustomobject]@{ AlreadyRolledBack = $true; RunDirectory = $runDir; Restored = 0; Removed = 0; LeftoverDirectories = @() }
        }
        throw 'Эта миграция уже откатана.'
    }
    if (@('completed', 'applying', 'rolling-back', 'rollback-failed') -notcontains [string]$manifest.status) {
        throw "Неизвестное состояние миграции: $($manifest.status). Откат невозможен."
    }

    # When rolling back a normally completed run, refuse to overwrite anything
    # the user changed after the migration. Check the whole run before touching a file.
    if ($Mode -eq 'Manual' -and $manifest.status -eq 'completed') {
        Set-GtnhProgress -ProgressState $ProgressState -Phase 'rollback-preflight' -Detail 'Проверка возможности отката…' -Determinate $false
        $conflicts = New-Object System.Collections.Generic.List[object]
        foreach ($op in $operations) {
            if ($op.status -ne 'done') { continue }
            $targetFull = Join-GtnhFullPath -Root $targetRoot -Relative ([string]$op.destRel)
            $targetKind = Get-GtnhPathKind $targetFull
            if ($op.action -eq 'add') {
                if ($targetKind -eq 'Missing') { continue }
                if ($targetKind -ne 'File') {
                    $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackTargetChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Добавленный миграцией файл «$($op.destRel)» больше не является обычным файлом."))
                    continue
                }
                try {
                    $currentHash = Get-GtnhFileSha256 $targetFull
                    if ($currentHash -ne $op.afterSha256) {
                        $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackTargetChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Файл «$($op.destRel)», добавленный миграцией, изменён после её завершения."))
                    }
                } catch {
                    $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackTargetChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Не удалось проверить файл «$($op.destRel)»: $($_.Exception.Message)"))
                }
            } else {
                if ($targetKind -ne 'File') {
                    $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackTargetChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Заменённый миграцией файл «$($op.destRel)» отсутствует или больше не является обычным файлом."))
                } else {
                    try {
                        $currentHash = Get-GtnhFileSha256 $targetFull
                        if ($currentHash -ne $op.afterSha256) {
                            $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackTargetChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Файл «$($op.destRel)» изменён после завершения миграции."))
                        }
                    } catch {
                        $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackTargetChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Не удалось проверить файл «$($op.destRel)»: $($_.Exception.Message)"))
                    }
                }
            }
            if ($op.action -eq 'replace') {
                $backupFull = Join-GtnhFullPath -Root $runDir -Relative ([string]$op.backupRel)
                if ((Get-GtnhPathKind $backupFull) -ne 'File') {
                    $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackBackupMissing' -RuleId $op.ruleId -Path $op.destRel -Message "Резервная копия исходного файла «$($op.destRel)» отсутствует."))
                } else {
                    try {
                        $backupHash = Get-GtnhFileSha256 $backupFull
                        if ($backupHash -ne $op.beforeSha256) {
                            $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackBackupChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Резервная копия исходного файла «$($op.destRel)» повреждена."))
                        }
                    } catch {
                        $conflicts.Add((New-GtnhIssue -Severity Error -Kind 'RollbackBackupChanged' -RuleId $op.ruleId -Path $op.destRel -Message "Не удалось проверить резервную копию «$($op.destRel)»: $($_.Exception.Message)"))
                    }
                }
            }
        }
        if ($conflicts.Count -gt 0) {
            $shown = @($conflicts | Select-Object -First 6 | ForEach-Object { $_.Message })
            if ($conflicts.Count -gt 6) { $shown += "…и ещё $($conflicts.Count - 6)" }
            $ex = New-Object System.InvalidOperationException(("Откат отменён: после миграции изменились файлы ({0}). Ничего не изменено.`n - {1}" -f $conflicts.Count, ($shown -join "`n - ")))
            $ex.Data['GtnhRollbackIssues'] = @($conflicts.ToArray())
            $ex.Data['GtnhRollbackConflict'] = $true
            throw $ex
        }
    }

    $manifest.status = 'rolling-back'
    $manifest.rollbackError = $null
    $manifest.rollback = [pscustomobject]@{
        mode          = $Mode
        startedAtUtc  = [DateTime]::UtcNow.ToString('o')
        completedAtUtc = $null
        restoredFiles = 0
        removedFiles  = 0
        alreadyOriginal = 0
        alreadyAbsent = 0
        leftoverDirectories = @()
    }
    Save-GtnhManifest -Manifest $manifest -ManifestPath $manifestPath
    Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'rollback-start'; time = [DateTime]::UtcNow.ToString('o'); mode = $Mode })

    try {
        $state = Get-GtnhJournalState -JournalPath $journalPath -Operations $operations
        $touched = @($state.Touched)
        $alreadyRolled = @($state.RolledBack)
        $pending = @($operations | Where-Object { ($touched -contains [int]$_.index) -and ($alreadyRolled -notcontains [int]$_.index) } | Sort-Object -Property @{Expression = { [int]$_.index }; Descending = $true })
        $step = 0
        foreach ($op in $pending) {
            $step++
            Set-GtnhProgress -ProgressState $ProgressState -Phase 'rollback' -Detail "Откат: $($op.destRel)" -Done ($step - 1) -Total $pending.Count -Determinate $true
            $targetFull = Join-GtnhFullPath -Root $targetRoot -Relative ([string]$op.destRel)
            $targetKind = Get-GtnhPathKind $targetFull
            if ($op.action -eq 'replace') {
                $backupFull = Join-GtnhFullPath -Root $runDir -Relative ([string]$op.backupRel)
                if ((Get-GtnhPathKind $backupFull) -ne 'File') { throw "Резервная копия исходного файла отсутствует: $($op.destRel)" }
                $backupHash = Get-GtnhFileSha256 $backupFull
                if ($backupHash -ne $op.beforeSha256) { throw "Резервная копия исходного файла повреждена: $($op.destRel)" }

                $alreadyOriginal = $false
                if ($targetKind -eq 'File') {
                    try {
                        if ((Get-GtnhFileSha256 $targetFull) -eq $op.beforeSha256) { $alreadyOriginal = $true }
                    } catch { }
                }
                if ($alreadyOriginal) {
                    Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'rollback-done'; time = [DateTime]::UtcNow.ToString('o'); op = [int]$op.index; result = 'already-original' })
                } else {
                    if ($targetKind -eq 'Directory' -or $targetKind -eq 'ReparseDirectory') {
                        throw "Нельзя восстановить файл «$($op.destRel)»: на его месте находится папка."
                    }
                    if ($targetKind -eq 'ReparseFile') {
                        throw "Нельзя восстановить файл «$($op.destRel)»: на его месте находится ссылка."
                    }
                    [void](Ensure-GtnhDestinationDirectory -TargetRoot $targetRoot -DestRel ([string]$op.destRel) -JournalPath $journalPath)
                    Copy-GtnhFileForce -SourceFull $backupFull -DestFull $targetFull
                    if ((Get-GtnhFileSha256 $targetFull) -ne $op.beforeSha256) {
                        throw "Контрольная сумма восстановленного файла не совпала: $($op.destRel)"
                    }
                    Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'rollback-done'; time = [DateTime]::UtcNow.ToString('o'); op = [int]$op.index; result = 'restored' })
                }
            } elseif ($op.action -eq 'add') {
                if ($targetKind -eq 'Missing') {
                    Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'rollback-done'; time = [DateTime]::UtcNow.ToString('o'); op = [int]$op.index; result = 'already-absent' })
                } elseif ($targetKind -eq 'File') {
                    Remove-GtnhFileForce -FullPath $targetFull
                    if ((Get-GtnhPathKind $targetFull) -ne 'Missing') { throw "Не удалось удалить добавленный миграцией файл: $($op.destRel)" }
                    Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'rollback-done'; time = [DateTime]::UtcNow.ToString('o'); op = [int]$op.index; result = 'removed' })
                } else {
                    throw "Нельзя удалить добавленный файл «$($op.destRel)»: на его месте находится папка или ссылка."
                }
            }
            $op.status = 'rolled-back'
            $op.rolledBackAtUtc = [DateTime]::UtcNow.ToString('o')
        }

        # Remove only directories created by this migration and only if they are still empty.
        $freshState = Get-GtnhJournalState -JournalPath $journalPath -Operations $operations
        $dirCandidates = @($freshState.CreatedDirs) + @($manifest.createdDirectories)
        $uniqueDirs = @($dirCandidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Sort-Object -Unique)
        $leftover = New-Object System.Collections.Generic.List[string]
        foreach ($dirRel in @($uniqueDirs | Sort-Object -Property @{Expression = { ($_ -split '/').Count }; Descending = $true })) {
            $dirFull = Join-GtnhFullPath -Root $targetRoot -Relative ([string]$dirRel)
            $kind = Get-GtnhPathKind $dirFull
            if ($kind -eq 'Missing') { continue }
            if ($kind -eq 'Directory') {
                $ext = ConvertTo-GtnhExtendedPath $dirFull
                if (@([IO.Directory]::GetFileSystemEntries($ext)).Count -eq 0) {
                    try { [IO.Directory]::Delete($ext, $false) } catch { $leftover.Add([string]$dirRel) }
                } else { $leftover.Add([string]$dirRel) }
            }
        }

        $events = @(Read-GtnhJournalEvents -JournalPath $journalPath)
        $restored = 0; $removed = 0; $alreadyOriginalCount = 0; $alreadyAbsentCount = 0
        foreach ($ev in $events) {
            if ([string]$ev.event -ne 'rollback-done') { continue }
            switch ([string]$ev.result) {
                'restored'         { $restored++ }
                'removed'          { $removed++ }
                'already-original' { $alreadyOriginalCount++ }
                'already-absent'   { $alreadyAbsentCount++ }
            }
        }
        $manifest.status = 'rolled-back'
        $manifest.rollback.completedAtUtc = [DateTime]::UtcNow.ToString('o')
        $manifest.rollback.restoredFiles = $restored
        $manifest.rollback.removedFiles = $removed
        $manifest.rollback.alreadyOriginal = $alreadyOriginalCount
        $manifest.rollback.alreadyAbsent = $alreadyAbsentCount
        $manifest.rollback.leftoverDirectories = @($leftover.ToArray())
        $manifest.operations = @($operations)
        Save-GtnhManifest -Manifest $manifest -ManifestPath $manifestPath
        Add-GtnhJournalEvent -JournalPath $journalPath -Event ([pscustomobject]@{ event = 'rollback-complete'; time = [DateTime]::UtcNow.ToString('o'); mode = $Mode })
        Set-GtnhProgress -ProgressState $ProgressState -Phase 'done' -Detail 'Откат завершён.' -Done $pending.Count -Total $pending.Count -Determinate $true
        return [pscustomobject]@{
            AlreadyRolledBack   = $false
            RunDirectory        = $runDir
            Restored            = $restored
            Removed             = $removed
            AlreadyOriginal     = $alreadyOriginalCount
            AlreadyAbsent       = $alreadyAbsentCount
            LeftoverDirectories = @($leftover.ToArray())
            Message             = 'Откат завершён.'
        }
    } catch {
        $failure = $_
        try {
            $failedManifest = Read-GtnhManifestByRun -RunDirectory $runDir
            $failedManifest.status = 'rollback-failed'
            $failedManifest.rollbackError = [string]$failure.Exception.Message
            Save-GtnhManifest -Manifest $failedManifest -ManifestPath $manifestPath
        } catch { }
        throw
    }
}

function Invoke-GtnhRollback {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$RunDirectory,
        [hashtable]$ProgressState = $null
    )
    $runDir = ConvertTo-GtnhFullPath $RunDirectory
    $manifest = Read-GtnhManifestByRun -RunDirectory $runDir
    if ($manifest.status -eq 'rolled-back') { throw 'Эта миграция уже откатана.' }
    $backupRoot = [IO.Path]::GetDirectoryName($runDir)
    $latest = Get-GtnhLatestActiveRun -BackupRoot $backupRoot -TargetRoot ([string]$manifest.targetRoot)
    if ($null -eq $latest -or -not [string]::Equals([string]$latest.RunDirectory, $runDir, [StringComparison]::OrdinalIgnoreCase)) {
        $newer = if ($null -ne $latest) { " Сначала откатите более позднюю миграцию: $($latest.RunDirectory)" } else { '' }
        throw "Эту миграцию нельзя откатить, пока существуют более поздние активные миграции этого инстанса.$newer"
    }
    return Invoke-GtnhRollbackInternal -RunDirectory $runDir -Mode Manual -ProgressState $ProgressState
}

Export-ModuleMember -Function @(
    'Read-GtnhProfile',
    'ConvertTo-GtnhLanguageCode',
    'Get-GtnhLanguage',
    'Set-GtnhLanguage',
    'Get-GtnhLanguageName',
    'Get-GtnhText',
    'Get-GtnhIssueText',
    'Get-GtnhProfiles',
    'New-GtnhPlan',
    'Invoke-GtnhMigration',
    'Invoke-GtnhRollback',
    'Get-GtnhHistory',
    'Get-GtnhLatestActiveRun',
    'Get-GtnhStatusLabel',
    'Get-GtnhActionLabel',
    'Format-GtnhSize',
    'Get-GtnhDefaultBackupRoot',
    'Get-GtnhPathKind',
    'Test-GtnhRuleSourceIsDirectory',
    'Resolve-GtnhMinecraftRoot',
    'Join-GtnhFullPath',
    'ConvertTo-GtnhFullPath',
    'ConvertTo-GtnhExtendedPath',
    'ConvertTo-SafeGtnhRelativePath',
    'Save-GtnhBaseProfile',
    'Reset-GtnhBaseProfile'
)
