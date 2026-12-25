$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$ModulePath = Join-Path $ProjectRoot 'src\GtnhMigrator.Core.psm1'
Import-Module $ModulePath -Force

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$script:Passed = 0
$script:Failed = 0
$script:Failures = New-Object System.Collections.Generic.List[string]
$script:TestRoot = Join-Path ([IO.Path]::GetTempPath()) ('GtnhMigratorTests-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($script:TestRoot)

function Assert-True {
    param($Condition, [string]$Message = '')
    if (-not $Condition) { throw "Ожидалось истинное условие. $Message" }
}
function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    if ($Expected -ne $Actual) {
        throw "Ожидалось [$Expected], получено [$Actual]. $Message"
    }
}
function Assert-Throws {
    param([scriptblock]$Action, [string]$Pattern = '', [string]$Message = '')
    $caught = $null
    try { & $Action | Out-Null } catch { $caught = $_ }
    if ($null -eq $caught) { throw 'Ожидалось исключение, но действие завершилось успешно.' }
    if ($Pattern -and $caught.Exception.Message -notmatch $Pattern) {
        throw "Сообщение исключения не соответствует /$Pattern/: $($caught.Exception.Message) $Message"
    }
    return $caught.Exception
}
function Assert-HasIssue {
    param($Plan, [string]$Kind, [string]$Severity = 'Error')
    $found = @($Plan.Issues | Where-Object { $_.Kind -eq $Kind -and $_.Severity -eq $Severity })
    if ($found.Count -eq 0) {
        $all = @($Plan.Issues | ForEach-Object { "$($_.Severity)/$($_.Kind): $($_.Message)" }) -join '; '
        throw "В плане нет сообщения $Severity/$Kind. Есть: $all"
    }
}
function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    Write-Host ("  {0}" -f $Name)
    try {
        & $Body
        $script:Passed++
    } catch {
        $script:Failed++
        $script:Failures.Add("$Name — $($_.Exception.Message)")
        Write-Host ("    ОШИБКА: " + $_.Exception.Message) -ForegroundColor Red
        if ($_.ScriptStackTrace) { Write-Host ("    " + ($_.ScriptStackTrace -replace "`r?`n", " | ")) -ForegroundColor DarkRed }
    }
}

function New-TestArea {
    param([string]$Name, [switch]$CustomFolders)
    $path = Join-Path $script:TestRoot $Name
    $src = if ($CustomFolders) { Join-Path $path 'Исходный инстанс (старый)' } else { Join-Path $path 'source' }
    $tgt = if ($CustomFolders) { Join-Path $path 'Новый инстанс' } else { Join-Path $path 'target' }
    $profiles = Join-Path $path 'profiles'
    foreach ($dir in @($src, $tgt, $profiles)) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    return @{
        Name     = $Name
        Path     = $path
        Src      = $src
        Tgt      = $tgt
        Profiles = $profiles
        Backups  = (Join-Path $path 'backups')
    }
}

function Write-TestFile {
    param([string]$Root, [string]$Rel, [string]$Content = '')
    $full = Join-Path $Root ($Rel.Replace('/', '\'))
    $parent = [IO.Path]::GetDirectoryName($full)
    if ($parent) { [void][IO.Directory]::CreateDirectory($parent) }
    [IO.File]::WriteAllText($full, $Content, $script:Utf8)
    return $full
}

function Write-TestLongFile {
    param([string]$Root, [string]$Rel, [string]$Content = '')
    $full = [IO.Path]::Combine($Root, $Rel.Replace('/', '\'))
    $ext = '\\?\' + $full
    $parent = $ext.Substring(0, $ext.LastIndexOf('\'))
    [void][IO.Directory]::CreateDirectory($parent)
    [IO.File]::WriteAllText($ext, $Content, $script:Utf8)
    return $full
}

function Write-TestRaw {
    param($Area, [string]$Name, [string]$Content)
    $full = Join-Path $Area.Profiles $Name
    [IO.File]::WriteAllText($full, $Content, $script:Utf8)
    return $full
}

function Read-TestFile {
    param([string]$Path)
    if (-not [IO.File]::Exists($Path)) { throw "Файл не существует: $Path" }
    return [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
}

function Write-TestProfile {
    param(
        $Area,
        [object[]]$Rules,
        [string]$Name = 'Test profile',
        [string]$File = 'profile.json',
        [int]$SchemaVersion = 1
    )
    $obj = [ordered]@{
        schemaVersion = $SchemaVersion
        name          = $Name
        description   = 'Automated test profile'
        rules         = @($Rules)
    }
    return Write-TestRaw -Area $Area -Name $File -Content ($obj | ConvertTo-Json -Depth 14)
}

function Write-TestDerivedProfile {
    param(
        $Area,
        [object[]]$Rules,
        [string]$Name = 'Мой профиль',
        [string]$File = 'my.profile.json',
        [string]$Extends = 'wiki-default'
    )
    $obj = [ordered]@{
        schemaVersion = 1
        name          = $Name
        description   = 'Automated derived profile'
        extends       = $Extends
        rules         = @($Rules)
    }
    return Write-TestRaw -Area $Area -Name $File -Content ($obj | ConvertTo-Json -Depth 14)
}

function Write-TestBaseProfile {
    param($Area, [object[]]$Rules, [string]$File = 'wiki-default.profile.json')
    return Write-TestProfile -Area $Area -Rules $Rules -Name 'wiki default' -File $File
}

function Get-TestTree {
    param([string]$Root)
    $files = @(Get-ChildItem -LiteralPath $Root -Recurse -Force -File | Sort-Object FullName)
    $sb = New-Object System.Text.StringBuilder
    foreach ($file in $files) {
        $rel = $file.FullName.Substring($Root.Length).TrimStart('\')
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        [void]$sb.AppendLine("$rel|$hash")
    }
    return $sb.ToString()
}

function Get-TestRun {
    param($Area, $Result)
    $text = [IO.File]::ReadAllText((Join-Path $Result.RunDirectory 'manifest.json'), [Text.Encoding]::UTF8)
    $m = $text | ConvertFrom-Json
    $m.operations = @($m.operations)
    return $m
}

function Get-TestJournal {
    param($Area, $Result)
    $events = New-Object System.Collections.Generic.List[object]
    $lines = [IO.File]::ReadAllLines((Join-Path $Result.RunDirectory 'journal.ndjson'), [Text.Encoding]::UTF8)
    foreach ($line in $lines) {
        if (-not [string]::IsNullOrWhiteSpace($line)) { $events.Add(($line | ConvertFrom-Json)) }
    }
    return @($events.ToArray())
}

Write-Host "GTNH Migrator — тесты ядра"
Write-Host ("Временная папка: " + $script:TestRoot)
Write-Host ''

try {
    Test-Case 'replace + add: план, применение, откат, неизменность источника' {
        $a = New-TestArea 'replace-add-rollback'
        $null = Write-TestFile $a.Src 'options.txt' 'new options'
        $null = Write-TestFile $a.Src 'added.txt' 'new file'
        $null = Write-TestFile $a.Tgt 'unrelated.txt' 'do not touch'
        $oldOptions = Write-TestFile $a.Tgt 'options.txt' 'old options target'
        $oldTime = [DateTime]::SpecifyKind([DateTime]::Parse('2020-01-02T03:04:05Z'), [DateTimeKind]::Utc)
        [IO.File]::SetLastWriteTimeUtc($oldOptions, $oldTime)
        $unrelatedBefore = Read-TestFile (Join-Path $a.Tgt 'unrelated.txt')
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'options'; title = 'Основные настройки'; source = 'options.txt'; destination = 'options.txt'; mode = 'replace' },
            [ordered]@{ id = 'extra'; title = 'Добавление'; source = 'added.txt'; destination = 'sub/added.txt'; mode = 'replace' }
        )
        $sourceBefore = Get-TestTree $a.Src
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 2 $plan.ExecutableCount 'В плане две операции.'
        Assert-Equal 1 $plan.CountReplace
        Assert-Equal 1 $plan.CountAdd
        Assert-Equal 'replace' $plan.Operations[0].Action
        Assert-Equal 'add' $plan.Operations[1].Action
        Assert-Equal 'old options target' (Read-TestFile $oldOptions) 'Предпросмотр не меняет цель.'

        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal $false $result.NoChanges
        Assert-Equal 1 $result.Added
        Assert-Equal 1 $result.Replaced
        Assert-Equal 'new options' (Read-TestFile $oldOptions)
        Assert-Equal 'new file' (Read-TestFile (Join-Path $a.Tgt 'sub\added.txt'))
        Assert-Equal 'do not touch' (Read-TestFile (Join-Path $a.Tgt 'unrelated.txt'))
        Assert-Equal $unrelatedBefore 'do not touch'
        Assert-Equal $sourceBefore (Get-TestTree $a.Src) 'Исходная папка не должна изменяться.'
        Assert-True (Test-Path -LiteralPath (Join-Path $result.RunDirectory 'manifest.json'))
        Assert-Equal 'old options target' (Read-TestFile (Join-Path $result.RunDirectory 'payload\options.txt'))
        $manifest = Get-TestRun $a $result
        Assert-Equal 'completed' $manifest.status
        Assert-Equal 2 @($manifest.operations).Count
        $journal = @(Get-TestJournal $a $result)
        Assert-True (@($journal | Where-Object { $_.event -eq 'done' }).Count -eq 2) 'В журнале два завершённых копирования.'

        $plan2 = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal 0 $plan2.ExecutableCount
        Assert-Equal 2 $plan2.CountUnchanged
        $noChange = Invoke-GtnhMigration -Plan $plan2 -BackupRoot $a.Backups
        Assert-Equal $true $noChange.NoChanges
        Assert-Equal $null $noChange.RunDirectory

        $rollback = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-Equal 1 $rollback.Restored
        Assert-Equal 1 $rollback.Removed
        Assert-Equal 'old options target' (Read-TestFile $oldOptions)
        Assert-Equal $oldTime (Get-Item -LiteralPath $oldOptions).LastWriteTimeUtc
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'added.txt')))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'sub\added.txt')))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'sub'))) 'Созданная миграцией пустая папка удаляется.'
        Assert-True (Test-Path -LiteralPath (Join-Path $a.Tgt 'unrelated.txt'))
        $manifest = Get-TestRun $a $result
        Assert-Equal 'rolled-back' $manifest.status
        Assert-Equal 1 $manifest.rollback.restoredFiles
        Assert-Equal 1 $manifest.rollback.removedFiles
        $null = Assert-Throws { Invoke-GtnhRollback -RunDirectory $result.RunDirectory } 'уже откатана'
    }

    Test-Case 'режим add сохраняет существующие файлы и добавляет только отсутствующие' {
        $a = New-TestArea 'add-mode'
        $null = Write-TestFile $a.Src 'data/a.txt' 'new a'
        $null = Write-TestFile $a.Src 'data/b.txt' 'new b'
        $keep = Write-TestFile $a.Tgt 'data/a.txt' 'keep me'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'only-new'; source = 'data'; destination = 'data'; mode = 'add' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 2 @($plan.Operations).Count
        Assert-Equal 'skip' @($plan.Operations | Where-Object { $_.DestRel -eq 'data/a.txt' })[0].Action
        Assert-Equal 'add' @($plan.Operations | Where-Object { $_.DestRel -eq 'data/b.txt' })[0].Action
        Assert-Equal 1 $plan.ExecutableCount
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 'keep me' (Read-TestFile $keep)
        Assert-Equal 'new b' (Read-TestFile (Join-Path $a.Tgt 'data\b.txt'))
        $manifest = Get-TestRun $a $result
        Assert-Equal 1 @($manifest.operations).Count 'Пропущенный файл не попадает в операции.'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $result.RunDirectory 'payload\data\a.txt')))
        $rollback = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-Equal 1 $rollback.Removed
        Assert-Equal 0 $rollback.Restored
        Assert-Equal 'keep me' (Read-TestFile $keep)
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'data\b.txt')))
        Assert-True (Test-Path -LiteralPath (Join-Path $a.Tgt 'data'))
    }

    Test-Case 'каталоги, include/exclude и glob с сохранением относительных путей' {
        $a = New-TestArea 'directory-and-glob'
        $null = Write-TestFile $a.Src 'config/app.cfg' 'new-app'
        $null = Write-TestFile $a.Src 'config/readme.txt' 'new-readme'
        $null = Write-TestFile $a.Src 'config/sub/deep.cfg' 'new-deep'
        $null = Write-TestFile $a.Src 'config/sub/keep.cfg' 'new-keep'
        $null = Write-TestFile $a.Src 'config/sub/skip.cfg' 'new-skip'
        $null = Write-TestFile $a.Src 'config/backup/old.cfg' 'new-backup'
        $null = Write-TestFile $a.Src 'shared/root.cfg' 'glob-root'
        $null = Write-TestFile $a.Src 'shared/a/nested.cfg' 'glob-nested'
        $null = Write-TestFile $a.Src 'shared/a/ignore.txt' 'glob-txt'
        $app = Write-TestFile $a.Tgt 'config/app.cfg' 'old-app'
        $null = Write-TestFile $a.Tgt 'config/existing.cfg' 'keep-existing'
        $null = Write-TestFile $a.Tgt 'config/readme.txt' 'keep-readme'
        $null = Write-TestFile $a.Tgt 'config/sub/skip.cfg' 'keep-skip'
        $profile = Write-TestProfile $a @(
            [ordered]@{
                id = 'configs'; source = 'config'; destination = 'config'; mode = 'replace'
                include = @('**/*.cfg'); exclude = @('**/skip.cfg', '**/backup/**')
            },
            [ordered]@{ id = 'shared'; source = 'shared/**/*.cfg'; destination = 'imported'; mode = 'replace' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 5 @($plan.Operations).Count
        $dests = @($plan.Operations | ForEach-Object { $_.DestRel })
        foreach ($expected in @('config/app.cfg', 'config/sub/deep.cfg', 'config/sub/keep.cfg', 'imported/root.cfg', 'imported/a/nested.cfg')) {
            Assert-True ($dests -contains $expected) "Ожидался файл $expected; есть: $($dests -join ', ')"
        }
        Assert-True ($dests -notcontains 'config/sub/skip.cfg')
        Assert-True ($dests -notcontains 'config/backup/old.cfg')
        Assert-True ($dests -notcontains 'config/readme.txt')
        Assert-True ($dests -notcontains 'imported/a/ignore.txt')
        Assert-Equal 1 $plan.CountReplace 'Заменяется только app.cfg.'
        Assert-Equal 4 $plan.CountAdd
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 'new-app' (Read-TestFile $app)
        Assert-Equal 'new-deep' (Read-TestFile (Join-Path $a.Tgt 'config\sub\deep.cfg'))
        Assert-Equal 'keep-existing' (Read-TestFile (Join-Path $a.Tgt 'config\existing.cfg'))
        Assert-Equal 'keep-readme' (Read-TestFile (Join-Path $a.Tgt 'config\readme.txt'))
        Assert-Equal 'keep-skip' (Read-TestFile (Join-Path $a.Tgt 'config\sub\skip.cfg'))
        Assert-Equal 'glob-root' (Read-TestFile (Join-Path $a.Tgt 'imported\root.cfg'))
        Assert-Equal 'glob-nested' (Read-TestFile (Join-Path $a.Tgt 'imported\a\nested.cfg'))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'imported\a\ignore.txt')))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'config\backup')))
        $null = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-Equal 'old-app' (Read-TestFile $app)
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'imported')))
        Assert-Equal 'keep-existing' (Read-TestFile (Join-Path $a.Tgt 'config\existing.cfg'))
        Assert-Equal 'keep-skip' (Read-TestFile (Join-Path $a.Tgt 'config\sub\skip.cfg'))
    }

    Test-Case 'одинаковые файлы не копируются и не создают резервную копию' {
        $a = New-TestArea 'unchanged'
        $null = Write-TestFile $a.Src 'same.bin' 'identical content'
        $same = Write-TestFile $a.Tgt 'same.bin' 'identical content'
        $before = Get-TestTree $a.Tgt
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'same'; source = 'same.bin'; destination = 'same.bin'; mode = 'replace' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 'unchanged' $plan.Operations[0].Action
        Assert-Equal 0 $plan.ExecutableCount
        Assert-Equal 0 $plan.BytesToCopy
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal $true $result.NoChanges
        Assert-Equal $null $result.RunDirectory
        Assert-True (-not (Test-Path -LiteralPath $a.Backups)) 'Для no-op резервная копия не нужна.'
        Assert-Equal $before (Get-TestTree $a.Tgt)
        Assert-Equal 'identical content' (Read-TestFile $same)
    }

    Test-Case 'конфликты: дубль назначения без учёта регистра и папка на месте файла' {
        $a = New-TestArea 'conflicts'
        $null = Write-TestFile $a.Src 'a.txt' 'AAA'
        $null = Write-TestFile $a.Src 'b.txt' 'BBB'
        $hit = Write-TestFile $a.Tgt 'conflict.txt' 'KEEP'
        $null = Write-TestFile $a.Tgt 'occupied/preexisting.txt' 'DIR-KEEP'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'one'; source = 'a.txt'; destination = 'conflict.txt'; mode = 'replace' },
            [ordered]@{ id = 'two'; source = 'b.txt'; destination = 'CONFLICT.TXT'; mode = 'replace' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $true $plan.HasErrors
        Assert-HasIssue $plan 'DuplicateDestination'
        Assert-Equal 1 @($plan.Operations).Count 'Вторая операция с тем же назначением отбрасывается.'
        $null = Assert-Throws { Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups } 'ошибки'
        Assert-Equal 'KEEP' (Read-TestFile $hit)
        Assert-True (-not (Test-Path -LiteralPath $a.Backups))

        $profile2 = Write-TestProfile $a @(
            [ordered]@{ id = 'into-dir'; source = 'a.txt'; destination = 'occupied'; mode = 'replace' }
        ) -File 'profile2.json'
        $plan2 = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile2
        Assert-Equal $true $plan2.HasErrors
        Assert-HasIssue $plan2 'DestinationIsDirectory'
        Assert-Equal 'DIR-KEEP' (Read-TestFile (Join-Path $a.Tgt 'occupied\preexisting.txt'))
    }

    Test-Case 'отсутствующий обязательный и необязательный источник, пустой glob, отключённое правило' {
        $a = New-TestArea 'missing-sources'
        $null = Write-TestFile $a.Src 'real.txt' 'REAL'
        [void][IO.Directory]::CreateDirectory((Join-Path $a.Src 'empty-dir'))
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'needed'; source = 'real.txt'; destination = 'real-copy.txt'; mode = 'replace' },
            [ordered]@{ id = 'optional-file'; source = 'missing.txt'; destination = 'missing.txt'; mode = 'replace'; required = $false },
            [ordered]@{ id = 'optional-glob'; source = 'nowhere/**/*.cfg'; destination = 'nowhere'; mode = 'replace'; required = $false },
            [ordered]@{ id = 'optional-empty-dir'; source = 'empty-dir'; destination = 'empty-dir'; mode = 'replace'; required = $false },
            [ordered]@{ id = 'optional-empty-glob'; source = 'empty-dir/*.cfg'; destination = 'x'; mode = 'replace'; required = $false },
            [ordered]@{ id = 'disabled'; source = 'absent-disabled.txt'; destination = 'absent-disabled.txt'; mode = 'replace'; enabled = $false }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 0 $plan.WarningCount 'Отсутствие или пустота необязательного источника — тихий пропуск без предупреждений.'
        foreach ($kind in @('OptionalSourceMissing', 'EmptyOptionalGlob', 'DirectoryNoMatches')) {
            Assert-Equal 0 @($plan.Issues | Where-Object { $_.Kind -eq $kind }).Count "Неожиданное предупреждение $kind."
        }
        Assert-Equal 1 $plan.ExecutableCount
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 'REAL' (Read-TestFile (Join-Path $a.Tgt 'real-copy.txt'))

        $profileReq = Write-TestProfile $a @(
            [ordered]@{ id = 'missing-required'; source = 'missing.txt'; destination = 'x.txt'; mode = 'replace' }
        ) -File 'required.json'
        $planReq = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profileReq
        Assert-Equal $true $planReq.HasErrors
        Assert-HasIssue $planReq 'MissingSource'

        $profileGlob = Write-TestProfile $a @(
            [ordered]@{ id = 'empty-glob'; source = 'empty-dir/*.cfg'; destination = 'x'; mode = 'replace' }
        ) -File 'empty-glob.json'
        $planGlob = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profileGlob
        Assert-Equal $true $planGlob.HasErrors
        Assert-HasIssue $planGlob 'EmptyGlob'
        $profileReqDir = Write-TestProfile $a @(
            [ordered]@{ id = 'empty-required-dir'; source = 'empty-dir'; destination = 'empty-dir'; mode = 'replace' }
        ) -File 'empty-required-dir.json'
        $planReqDir = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profileReqDir
        Assert-Equal $true $planReqDir.HasErrors
        Assert-HasIssue $planReqDir 'DirectoryNoMatches'
    }

    Test-Case 'валидация JSON-профилей и путей' {
        $a = New-TestArea 'invalid-profiles'
        $validRule = [ordered]@{ id = 'r'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        $cases = [ordered]@{
            'bad-json.json' = '{ not json'
            'schema2.json' = ([ordered]@{ schemaVersion = 2; name = 'x'; rules = @($validRule) } | ConvertTo-Json -Depth 10)
            'bad-mode.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = 'a'; destination = 'a'; mode = 'move' }) } | ConvertTo-Json -Depth 10)
            'absolute-source.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = 'C:\secret.txt'; destination = 'a'; mode = 'replace' }) } | ConvertTo-Json -Depth 10)
            'absolute-dest.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = 'a'; destination = '/tmp/a'; mode = 'replace' }) } | ConvertTo-Json -Depth 10)
            'traversal.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = '../secret'; destination = 'a'; mode = 'replace' }) } | ConvertTo-Json -Depth 10)
            'traversal-dest.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = 'a'; destination = 'a/../../evil'; mode = 'replace' }) } | ConvertTo-Json -Depth 10)
            'duplicate-id.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @($validRule, $validRule) } | ConvertTo-Json -Depth 10)
            'no-rules.json' = ([ordered]@{ schemaVersion = 1; name = 'x' } | ConvertTo-Json -Depth 10)
            'empty-rules.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @() } | ConvertTo-Json -Depth 10)
            'all-disabled.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = 'a'; destination = 'a'; mode = 'replace'; enabled = $false }) } | ConvertTo-Json -Depth 10)
            'no-name.json' = ([ordered]@{ schemaVersion = 1; rules = @($validRule) } | ConvertTo-Json -Depth 10)
            'wildcard-dest.json' = ([ordered]@{ schemaVersion = 1; name = 'x'; rules = @([ordered]@{ id = 'r'; source = 'a'; destination = 'out/*.txt'; mode = 'replace' }) } | ConvertTo-Json -Depth 10)
        }
        foreach ($name in $cases.Keys) {
            $path = Write-TestRaw $a $name $cases[$name]
            $null = Assert-Throws { Read-GtnhProfile -Path $path } '' "Профиль $name должен быть отклонён."
        }
        $goodPath = Write-TestProfile $a @($validRule) -Name 'Хороший профиль'
        $good = Read-GtnhProfile -Path $goodPath
        Assert-Equal 'Хороший профиль' $good.Name
        Assert-Equal 1 $good.EnabledRuleCount
        Assert-Equal 'a.txt' $good.Rules[0].Source
    }

    Test-Case 'опасные корневые папки отклоняются до сканирования' {
        $a = New-TestArea 'root-safety'
        $null = Write-TestFile $a.Src 'a.txt' 'A'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'r'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $null = Assert-Throws { New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Src -ProfilePath $profile } 'совпадать|вкладываться'
        $inside = Join-Path $a.Src 'nested-target'
        [void][IO.Directory]::CreateDirectory($inside)
        $null = Assert-Throws { New-GtnhPlan -SourceRoot $a.Src -TargetRoot $inside -ProfilePath $profile } 'совпадать|вкладываться'
        $outer = Join-Path $a.Tgt 'outer'
        $nestedSource = Join-Path $outer 'nested-source'
        [void][IO.Directory]::CreateDirectory($nestedSource)
        $null = Assert-Throws { New-GtnhPlan -SourceRoot $nestedSource -TargetRoot $a.Tgt -ProfilePath $profile } 'совпадать|вкладываться'
        $null = Assert-Throws { New-GtnhPlan -SourceRoot (Join-Path $a.Path 'no-such-src') -TargetRoot $a.Tgt -ProfilePath $profile } 'не найден'
        $null = Assert-Throws { New-GtnhPlan -SourceRoot $a.Src -TargetRoot (Join-Path $a.Path 'no-such-tgt') -ProfilePath $profile } 'не найден'
        $targetFile = Write-TestFile $a.Path 'target-is-file.txt' 'file'
        $null = Assert-Throws { New-GtnhPlan -SourceRoot $a.Src -TargetRoot $targetFile -ProfilePath $profile } 'не является обычной папкой'
    }

    Test-Case 'путь .minecraft принимается напрямую или определяется внутри выбранного инстанса' {
        $a = New-TestArea 'minecraft-root'
        $instance = Join-Path $a.Path 'GTNH instance'
        $mc = Join-Path $instance '.minecraft'
        [void][IO.Directory]::CreateDirectory($mc)
        $other = Join-Path $a.Path 'not-an-instance'
        [void][IO.Directory]::CreateDirectory($other)
        Assert-Equal (ConvertTo-GtnhFullPath $mc) (Resolve-GtnhMinecraftRoot $mc)
        Assert-Equal (ConvertTo-GtnhFullPath $mc) (Resolve-GtnhMinecraftRoot $instance)
        $null = Assert-Throws { Resolve-GtnhMinecraftRoot $other } 'Укажите папку .minecraft'
    }

    Test-Case 'запрос отмены прерывает проверку до выполнения миграции' {
        $a = New-TestArea 'cancel-plan'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $planPath = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $progress = [hashtable]::Synchronized(@{ CancelRequested = $true })
        $caught = Assert-Throws { New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $planPath -ProgressState $progress } 'отменена'
        Assert-True ($caught -is [OperationCanceledException]) 'Отмена должна быть отдельным исключением, а не ошибкой файлов.'
        Assert-True (-not (Test-Path -LiteralPath $a.Backups))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'a.txt')))
    }

    Test-Case 'устаревший план не записывает ничего, если файлы изменились после предпросмотра' {
        $a = New-TestArea 'stale-plan'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'b.txt' 'new-b'
        $targetA = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $targetB = Write-TestFile $a.Tgt 'b.txt' 'old-b'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' },
            [ordered]@{ id = 'b'; source = 'b.txt'; destination = 'b.txt'; mode = 'replace' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        $null = Write-TestFile $a.Tgt 'b.txt' 'user-edit'
        $null = Assert-Throws { Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups } 'устарел|изменились'
        Assert-Equal 'old-a' (Read-TestFile $targetA) 'Первая операция не должна примениться до проверки всего плана.'
        Assert-Equal 'user-edit' (Read-TestFile $targetB)
        Assert-True (-not (Test-Path -LiteralPath $a.Backups))

        $null = Write-TestFile $a.Tgt 'b.txt' 'old-b'
        $plan2 = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        $null = Write-TestFile $a.Src 'b.txt' 'source-changed'
        $null = Assert-Throws { Invoke-GtnhMigration -Plan $plan2 -BackupRoot $a.Backups } 'устарел|изменились'
        Assert-Equal 'old-a' (Read-TestFile $targetA)
        Assert-Equal 'old-b' (Read-TestFile $targetB)
        Assert-True (-not (Test-Path -LiteralPath $a.Backups))
    }

    Test-Case 'сбой при замене запускает автоматический откат уже применённых файлов' {
        $a = New-TestArea 'auto-rollback'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'b.txt' 'new-b'
        $null = Write-TestFile $a.Src 'c.txt' 'new-c'
        $ta = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $tb = Write-TestFile $a.Tgt 'b.txt' 'old-b'
        $tc = Write-TestFile $a.Tgt 'c.txt' 'old-c'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' },
            [ordered]@{ id = 'b'; source = 'b.txt'; destination = 'b.txt'; mode = 'replace' },
            [ordered]@{ id = 'c'; source = 'c.txt'; destination = 'c.txt'; mode = 'replace' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal 3 $plan.ExecutableCount
        $lock = [IO.File]::Open($tb, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
        try {
            $err = Assert-Throws { Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups } 'автоматически отменены'
        } finally {
            $lock.Dispose()
        }
        Assert-Equal 'old-a' (Read-TestFile $ta)
        Assert-Equal 'old-b' (Read-TestFile $tb) 'Неизменённый файл остаётся исходным, даже если он был заблокирован.'
        Assert-Equal 'old-c' (Read-TestFile $tc) 'До третьего файла выполнение не дошло.'
        $runs = @(Get-GtnhHistory -BackupRoot $a.Backups)
        Assert-Equal 1 $runs.Count
        $m = $runs[0]
        Assert-Equal 'rolled-back' $m.status
        Assert-Equal 'Auto' $m.rollback.mode
        Assert-True (-not [string]::IsNullOrWhiteSpace($m.error))
        Assert-True ($m.rollback.completedAtUtc.Length -gt 0)
        Assert-Equal $null (Get-GtnhLatestActiveRun -BackupRoot $a.Backups -TargetRoot $a.Tgt)
        $events = @(Get-TestJournal $a @{ RunDirectory = $m.RunDirectory })
        Assert-True (@($events | Where-Object { $_.event -eq 'rollback-complete' }).Count -eq 1)
    }

    Test-Case 'сбой при создании новой папки также откатывает уже заменённый файл' {
        $a = New-TestArea 'auto-rollback-add-dir'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'payload/deep/b.txt' 'new-b'
        $ta = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' },
            [ordered]@{ id = 'payload'; source = 'payload'; destination = 'newdir'; mode = 'add' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        $blocker = Write-TestFile $a.Tgt 'newdir' 'user file blocks directory'
        $err = Assert-Throws { Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups } 'автоматически отменены'
        Assert-Equal 'old-a' (Read-TestFile $ta)
        Assert-Equal 'user file blocks directory' (Read-TestFile $blocker)
        $runs = @(Get-GtnhHistory -BackupRoot $a.Backups)
        Assert-Equal 'rolled-back' $runs[0].status
        Assert-True (@($runs[0].rollback.leftoverDirectories).Count -eq 0)
    }

    Test-Case 'ручной откат не перезаписывает файлы, изменённые пользователем после миграции' {
        $a = New-TestArea 'manual-rollback-guard'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'added.txt' 'added-new'
        $ta = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' },
            [ordered]@{ id = 'added'; source = 'added.txt'; destination = 'added.txt'; mode = 'add' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        $addedTarget = Join-Path $a.Tgt 'added.txt'
        $null = Write-TestFile $a.Tgt 'added.txt' 'user-changed-added'
        $ex = Assert-Throws { Invoke-GtnhRollback -RunDirectory $result.RunDirectory } 'Откат отменён|изменён'
        Assert-True ($null -ne $ex.Data['GtnhRollbackIssues']) 'Конфликтующие файлы должны быть перечислены.'
        Assert-Equal 'new-a' (Read-TestFile $ta) 'До проверки всех файлов откат не начинается.'
        Assert-Equal 'user-changed-added' (Read-TestFile $addedTarget)
        $m = Get-TestRun $a $result
        Assert-Equal 'completed' $m.status

        $null = Write-TestFile $a.Tgt 'added.txt' 'added-new'
        $null = Write-TestFile $a.Tgt 'a.txt' 'user-changed-a'
        $null = Assert-Throws { Invoke-GtnhRollback -RunDirectory $result.RunDirectory } 'Откат отменён|изменён'
        Assert-Equal 'user-changed-a' (Read-TestFile $ta)
        Assert-Equal 'added-new' (Read-TestFile $addedTarget)

        $null = Write-TestFile $a.Tgt 'a.txt' 'new-a'
        $null = Write-TestFile $a.Tgt 'added.txt' 'added-new'
        $rb = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-Equal 1 $rb.Restored
        Assert-Equal 1 $rb.Removed
        Assert-Equal 'old-a' (Read-TestFile $ta)
        Assert-True (-not (Test-Path -LiteralPath $addedTarget))
    }

    Test-Case 'откатывать можно только последнюю активную миграцию этого инстанса' {
        $a = New-TestArea 'rollback-order'
        $null = Write-TestFile $a.Src 'a.txt' 'v1'
        $ta = Write-TestFile $a.Tgt 'a.txt' 'original'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $plan1 = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        $run1 = Invoke-GtnhMigration -Plan $plan1 -BackupRoot $a.Backups
        Assert-Equal 'v1' (Read-TestFile $ta)
        $null = Write-TestFile $a.Src 'a.txt' 'v2'
        $plan2 = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        $run2 = Invoke-GtnhMigration -Plan $plan2 -BackupRoot $a.Backups
        Assert-Equal 'v2' (Read-TestFile $ta)
        Assert-Equal $run2.RunDirectory (Get-GtnhLatestActiveRun -BackupRoot $a.Backups -TargetRoot $a.Tgt).RunDirectory
        $null = Assert-Throws { Invoke-GtnhRollback -RunDirectory $run1.RunDirectory } 'более поздн|активные'
        Assert-Equal 'v2' (Read-TestFile $ta)
        $null = Invoke-GtnhRollback -RunDirectory $run2.RunDirectory
        Assert-Equal 'v1' (Read-TestFile $ta)
        Assert-Equal $run1.RunDirectory (Get-GtnhLatestActiveRun -BackupRoot $a.Backups -TargetRoot $a.Tgt).RunDirectory
        $null = Invoke-GtnhRollback -RunDirectory $run1.RunDirectory
        Assert-Equal 'original' (Read-TestFile $ta)
        Assert-Equal $null (Get-GtnhLatestActiveRun -BackupRoot $a.Backups -TargetRoot $a.Tgt)
        Assert-Equal 2 @(Get-GtnhHistory -BackupRoot $a.Backups).Count
    }

    Test-Case 'кириллица и пробелы в путях, именах файлов и правилах' {
        $a = New-TestArea 'cyrillic' -CustomFolders
        $null = Write-TestFile $a.Src 'настройки/параметры игры.txt' 'новые параметры'
        $targetFile = Write-TestFile $a.Tgt 'настройки/параметры игры.txt' 'старые параметры'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'ru-rule'; title = 'Настройки игры'; source = 'настройки'; destination = 'настройки'; mode = 'replace' }
        ) -Name 'Профиль с кириллицей' -File 'профиль.json'
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 'настройки/параметры игры.txt' $plan.Operations[0].DestRel
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 'новые параметры' (Read-TestFile $targetFile)
        $null = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-Equal 'старые параметры' (Read-TestFile $targetFile)
        Assert-True (Test-Path -LiteralPath (Join-Path $a.Path 'Новый инстанс'))
    }

    Test-Case 'файл и вложенный в него путь назначения конфликтуют' {
        $a = New-TestArea 'prefix-conflict'
        $null = Write-TestFile $a.Src 'item' 'item-file'
        $null = Write-TestFile $a.Src 'payload/child/x.txt' 'child'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'file'; source = 'item'; destination = 'node'; mode = 'replace' },
            [ordered]@{ id = 'tree'; source = 'payload'; destination = 'node'; mode = 'add' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $true $plan.HasErrors
        Assert-HasIssue $plan 'DestinationPrefixConflict'
        $null = Assert-Throws { Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups } 'ошибки'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'node')))
    }

    Test-Case 'read-only файл назначения заменяется и восстанавливается с атрибутом' {
        $a = New-TestArea 'readonly-target'
        $null = Write-TestFile $a.Src 'a.txt' 'new readonly test'
        $target = Write-TestFile $a.Tgt 'a.txt' 'old readonly test'
        [IO.File]::SetAttributes($target, [IO.FileAttributes]::ReadOnly)
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        try {
            $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
            Assert-Equal $false $plan.HasErrors
            $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
            Assert-Equal 'new readonly test' (Read-TestFile $target)
            $null = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
            Assert-Equal 'old readonly test' (Read-TestFile $target)
            $attrs = [IO.File]::GetAttributes($target)
            Assert-True (($attrs -band [IO.FileAttributes]::ReadOnly) -ne 0) 'После отката должен вернуться атрибут ReadOnly.'
        } finally {
            if ([IO.File]::Exists($target)) { [IO.File]::SetAttributes($target, [IO.FileAttributes]::Normal) }
        }
    }

    Test-Case 'корневой источник, рекурсивный glob и длинные пути больше 260 символов' {
        $a = New-TestArea 'root-glob-and-long-path'
        $null = Write-TestFile $a.Src 'a.txt' 'root-a'
        $null = Write-TestFile $a.Src 'note-root.txt' 'note-root'
        $null = Write-TestFile $a.Src 'sub/b.txt' 'nested-b'
        $null = Write-TestFile $a.Src 'deep/a/note-deep.txt' 'note-deep'
        $segments = @()
        for ($i = 1; $i -le 8; $i++) { $segments += ('l' + ('x' * 32) + '-{0:D2}' -f $i) }
        $longRel = 'long/' + ($segments -join '/') + '/payload.bin'
        $sourceLong = Write-TestLongFile $a.Src $longRel 'long-path-content'
        Assert-True ($sourceLong.Length -gt 260) 'Фикстура должна превышать обычный предел MAX_PATH.'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'root-files'; source = '.'; destination = 'copy-all'; mode = 'replace'; include = @('*.txt') },
            [ordered]@{ id = 'notes'; source = '**/note-*.txt'; destination = 'notes'; mode = 'replace' },
            [ordered]@{ id = 'long'; source = 'long'; destination = 'long-copy'; mode = 'replace'; include = @('**/*.bin') }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 5 $plan.ExecutableCount
        $destRels = @($plan.Operations | ForEach-Object { $_.DestRel })
        Assert-True ($destRels -contains 'copy-all/a.txt')
        Assert-True ($destRels -contains 'copy-all/note-root.txt')
        Assert-True ($destRels -contains 'notes/note-root.txt')
        Assert-True ($destRels -contains 'notes/deep/a/note-deep.txt')
        $longDestRel = 'long-copy/' + ($segments -join '/') + '/payload.bin'
        Assert-True ($destRels -contains $longDestRel)
        Assert-True ($destRels -notcontains 'copy-all/sub/b.txt') 'include *.txt не должен захватывать вложенные файлы.'
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        $targetLong = [IO.Path]::Combine($a.Tgt, $longDestRel.Replace('/', '\'))
        Assert-True ((('\\?\' + $targetLong).Length) -gt 260)
        Assert-Equal 'long-path-content' ([IO.File]::ReadAllText(('\\?\' + $targetLong)))
        Assert-Equal 'note-deep' (Read-TestFile (Join-Path $a.Tgt 'notes\deep\a\note-deep.txt'))
        Assert-Equal 'nested-b' (Read-TestFile (Join-Path $a.Src 'sub\b.txt'))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'copy-all\sub\b.txt')))
        $readme = Get-TestRun $a $result
        Assert-Equal 'completed' $readme.status
        $null = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-True (-not [IO.File]::Exists(('\\?\' + $targetLong)))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'notes')))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'copy-all')))
    }

    Test-Case 'откат не удаляет созданные папки, если в них появились другие файлы' {
        $a = New-TestArea 'rollback-leftover-dirs'
        $null = Write-TestFile $a.Src 'incoming/deep/file.txt' 'from migration'
        $profile = Write-TestProfile $a @(
            [ordered]@{ id = 'incoming'; source = 'incoming'; destination = 'added'; mode = 'add' }
        )
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profile
        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        $userFile = Write-TestFile $a.Tgt 'added/deep/user.txt' 'user data'
        $rb = Invoke-GtnhRollback -RunDirectory $result.RunDirectory
        Assert-Equal 1 $rb.Removed
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $a.Tgt 'added\deep\file.txt')))
        Assert-Equal 'user data' (Read-TestFile $userFile) 'Пользовательский файл не должен удаляться.'
        Assert-True (Test-Path -LiteralPath (Join-Path $a.Tgt 'added\deep'))
        Assert-True (@($rb.LeftoverDirectories) -contains 'added/deep')
        Assert-True (@($rb.LeftoverDirectories) -contains 'added')
    }

    Test-Case 'переменная GTNH_MIGRATOR_BACKUP_ROOT задаёт папку резервных копий по умолчанию' {
        $a = New-TestArea 'backup-root-env'
        $override = Join-Path $a.Path 'custom-backups'
        $old = $env:GTNH_MIGRATOR_BACKUP_ROOT
        try {
            $env:GTNH_MIGRATOR_BACKUP_ROOT = $override
            $resolved = Get-GtnhDefaultBackupRoot -AppRoot $a.Path
            Assert-Equal $override $resolved
        } finally {
            if ($null -eq $old) { Remove-Item Env:\GTNH_MIGRATOR_BACKUP_ROOT -ErrorAction SilentlyContinue }
            else { $env:GTNH_MIGRATOR_BACKUP_ROOT = $old }
        }
    }

    Test-Case 'список профилей показывает валидные и ошибочные JSON-файлы' {
        $a = New-TestArea 'profile-list'
        $good = Write-TestProfile $a @(
            [ordered]@{ id = 'r'; source = 'a'; destination = 'a'; mode = 'replace' }
        ) -Name 'База тестовая' -File 'wiki-default.profile.json'
        $derived = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my'; source = 'a'; destination = 'b'; mode = 'replace' }
        ) -Name 'Мой профиль'
        $legacy = Write-TestProfile $a @(
            [ordered]@{ id = 'legacy'; source = 'a'; destination = 'a'; mode = 'replace' }
        ) -Name 'Старый standalone' -File 'legacy.profile.json'
        $bad = Write-TestRaw $a 'bad.profile.json' '{ bad'
        $ignored = Join-Path $a.Profiles 'notes.txt'
        [IO.File]::WriteAllText($ignored, 'not a profile', $script:Utf8)
        $list = @(Get-GtnhProfiles -ProfileDirectory $a.Profiles)
        Assert-Equal 4 $list.Count
        $goodItem = @($list | Where-Object { $_.FileName -eq 'wiki-default.profile.json' })[0]
        $derivedItem = @($list | Where-Object { $_.FileName -eq 'my.profile.json' })[0]
        $legacyItem = @($list | Where-Object { $_.FileName -eq 'legacy.profile.json' })[0]
        $badItem = @($list | Where-Object { $_.FileName -eq 'bad.profile.json' })[0]
        Assert-Equal $true $goodItem.Valid
        Assert-Equal $true $goodItem.IsBase
        Assert-Equal 'База тестовая' $goodItem.DisplayName
        Assert-Equal 1 $goodItem.RuleCount
        Assert-Equal $true $derivedItem.Valid
        Assert-Equal $true $derivedItem.IsDerived
        Assert-Equal 'wiki-default' $derivedItem.Extends
        Assert-Equal 1 $derivedItem.BaseRuleCount
        Assert-Equal 1 $derivedItem.OwnRuleCount
        Assert-Equal $false $legacyItem.Valid
        Assert-True ($legacyItem.Error -match 'расширять') 'Standalone-профиль в папке profiles должен быть отклонён.'
        Assert-True (-not ([string]$goodItem.Path).StartsWith('\\?\')) 'Путь профиля не должен содержать префикс расширенного пути.'
        Assert-Equal $false $badItem.Valid
        Assert-True (-not [string]::IsNullOrWhiteSpace($badItem.Error))
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $goodItem.Path
        Assert-True (-not ([string]$plan.ProfilePath).StartsWith('\\?\')) 'Путь профиля в плане должен быть обычным.'
        $roundTrip = ConvertTo-GtnhFullPath ('\\?\' + [IO.Path]::GetFullPath($a.Path))
        Assert-Equal ([IO.Path]::GetFullPath($a.Path)) $roundTrip 'Расширенный путь нормализуется обратно.'
    }

    Test-Case 'производный профиль включает базу wiki default и уникальные правила' {
        $a = New-TestArea 'derived-profile'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'custom.dat' 'custom-data'
        $targetA = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $null = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'base-a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $profilePath = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my-custom'; title = 'Мой custom.dat'; source = 'custom.dat'; destination = 'config/custom.dat'; mode = 'replace' }
        ) -Name 'Мой GTNH'
        $profile = Read-GtnhProfile -Path $profilePath
        Assert-Equal 'wiki-default' $profile.Extends
        Assert-Equal 'wiki default' $profile.BaseProfileName
        Assert-Equal 1 $profile.BaseRuleCount
        Assert-Equal 1 $profile.OwnRuleCount
        Assert-Equal 2 $profile.EnabledRuleCount
        Assert-Equal 2 @($profile.Rules).Count
        Assert-Equal 'base' $profile.Rules[0].Origin
        Assert-Equal 'custom' $profile.Rules[1].Origin
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profilePath
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 'wiki-default' $plan.Extends
        Assert-Equal 1 $plan.BaseRuleCount
        Assert-Equal 1 $plan.CustomRuleCount
        Assert-Equal 2 $plan.ProfileRuleCount
        Assert-Equal 1 $plan.CountReplace
        Assert-Equal 1 $plan.CountAdd
        $null = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 'new-a' (Read-TestFile $targetA)
        Assert-Equal 'custom-data' (Read-TestFile (Join-Path $a.Tgt 'config\custom.dat'))
        $m = @(Get-GtnhHistory -BackupRoot $a.Backups)[0]
        Assert-Equal 'wiki-default' $m.profileExtends
        Assert-Equal 'base' @($m.operations | Where-Object { $_.ruleId -eq 'base-a' })[0].ruleOrigin
        Assert-Equal 'custom' @($m.operations | Where-Object { $_.ruleId -eq 'my-custom' })[0].ruleOrigin
    }

    Test-Case 'уникальное правило не может перекрыть или изменить правило wiki default' {
        $a = New-TestArea 'derived-immutable-base'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'custom.dat' 'custom-data'
        $null = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $null = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'base-a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $profilePath = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my-override'; source = 'custom.dat'; destination = 'a.txt'; mode = 'add' }
        ) -Name 'Попытка перекрыть базу'
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profilePath
        Assert-Equal $true $plan.HasErrors
        Assert-HasIssue $plan 'DuplicateDestination'
        $opsForA = @($plan.Operations | Where-Object { $_.DestRel -eq 'a.txt' })
        Assert-Equal 1 $opsForA.Count
        Assert-Equal 'base-a' $opsForA[0].RuleId
        Assert-Equal 'base' $opsForA[0].Origin
        Assert-Equal 'replace' $opsForA[0].Mode
        $null = Assert-Throws { Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups } 'ошибки'
        Assert-True (-not (Test-Path -LiteralPath $a.Backups))
    }

    Test-Case 'производный профиль без уникальных правил и с выключенными правилами остаётся валидным' {
        $a = New-TestArea 'derived-empty-additions'
        $null = Write-TestFile $a.Src 'a.txt' 'A'
        $null = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'base-a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $emptyPath = Write-TestDerivedProfile $a @() -Name 'Только база' -File 'empty.profile.json'
        $empty = Read-GtnhProfile -Path $emptyPath
        Assert-Equal 1 $empty.EnabledRuleCount
        Assert-Equal 1 $empty.BaseRuleCount
        Assert-Equal 0 $empty.OwnRuleCount
        $planEmpty = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $emptyPath
        Assert-Equal $false $planEmpty.HasErrors
        Assert-Equal 1 $planEmpty.ExecutableCount
        Assert-Equal 0 $planEmpty.CustomRuleCount
        $disabledPath = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my-off'; source = 'a.txt'; destination = 'b.txt'; mode = 'replace'; enabled = $false }
        ) -Name 'С выключенным правилом' -File 'disabled.profile.json'
        $disabled = Read-GtnhProfile -Path $disabledPath
        Assert-Equal 1 $disabled.EnabledRuleCount
        Assert-Equal 0 $disabled.OwnRuleCount
        Assert-Equal $false $disabled.OwnRules[0].Enabled
        Assert-Equal 'custom' $disabled.OwnRules[0].Origin
        $planDisabled = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $disabledPath
        Assert-Equal $false $planDisabled.HasErrors
        Assert-Equal 0 $planDisabled.CustomRuleCount
        Assert-Equal 1 $planDisabled.ExecutableCount
    }

    Test-Case 'производный профиль невозможен без базы и без extends' {
        $a = New-TestArea 'derived-missing-base'
        $noBase = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my'; source = 'a'; destination = 'b'; mode = 'replace' }
        ) -Name 'Сирота' -File 'orphan.profile.json'
        $null = Assert-Throws { Read-GtnhProfile -Path $noBase } 'Не найден базовый'
        $list = @(Get-GtnhProfiles -ProfileDirectory $a.Profiles)
        Assert-Equal $false @($list | Where-Object { $_.FileName -eq 'orphan.profile.json' })[0].Valid
        $null = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'base-a'; source = 'a'; destination = 'a'; mode = 'replace' }
        )
        $otherBase = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my'; source = 'a'; destination = 'b'; mode = 'replace' }
        ) -Name 'Неверная база' -File 'wrong-base.profile.json' -Extends 'some-other-profile'
        $null = Assert-Throws { Read-GtnhProfile -Path $otherBase } 'только базовый профиль wiki-default'
    }

    Test-Case 'конфликт id и конфликт двух уникальных правил в производном профиле' {
        $a = New-TestArea 'derived-conflicts'
        $null = Write-TestFile $a.Src 'a.txt' 'A'
        $null = Write-TestFile $a.Src 'b.txt' 'B'
        $null = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'same-id'; source = 'a.txt'; destination = 'base/a.txt'; mode = 'replace' }
        )
        $dupIdPath = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'same-id'; source = 'b.txt'; destination = 'base/b.txt'; mode = 'replace' }
        ) -Name 'Дубль id' -File 'dup-id.profile.json'
        $planId = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $dupIdPath
        Assert-Equal $true $planId.HasErrors
        Assert-HasIssue $planId 'DuplicateRuleId'
        $dupDestPath = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my-one'; source = 'a.txt'; destination = 'custom/out.txt'; mode = 'replace' },
            [ordered]@{ id = 'my-two'; source = 'b.txt'; destination = 'CUSTOM/OUT.TXT'; mode = 'add' }
        ) -Name 'Дубль назначения' -File 'dup-dest.profile.json'
        $planDest = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $dupDestPath
        Assert-Equal $true $planDest.HasErrors
        Assert-HasIssue $planDest 'DuplicateDestination'
        Assert-Equal 2 $planDest.ExecutableCount 'Остаются правило базы и первое уникальное правило; второе блокируется конфликтом.'
    }

    Test-Case 'редактор базы сохраняет правила, резервную копию и обновляет производные профили' {
        $a = New-TestArea 'base-editor-save'
        $null = Write-TestFile $a.Src 'a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'b.txt' 'new-b'
        $null = Write-TestFile $a.Src 'custom.dat' 'custom-data'
        $targetA = Write-TestFile $a.Tgt 'a.txt' 'old-a'
        $basePath = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'base-a'; title = 'Старое A'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace'; required = $false },
            [ordered]@{ id = 'base-b'; title = 'Старое B'; source = 'b.txt'; destination = 'b.txt'; mode = 'replace'; required = $false; enabled = $false }
        )
        $derivedPath = Write-TestDerivedProfile $a @(
            [ordered]@{ id = 'my-custom'; source = 'custom.dat'; destination = 'config/custom.dat'; mode = 'replace' }
        ) -Name 'Профиль поверх изменяемой базы'
        $baseBackups = Join-Path $a.Path 'base-backups'
        $rules = @(
            [pscustomobject]@{ Id = 'base-a'; Title = 'Новое A'; Source = 'a.txt'; Destination = 'a.txt'; Mode = 'replace'; Include = @('*.txt'); Exclude = @('skip-*'); Required = $false; Enabled = $true },
            [pscustomobject]@{ Id = 'base-new'; Title = 'Новый B'; Source = 'b.txt'; Destination = 'new/b.txt'; Mode = 'add'; Include = @(); Exclude = @(); Required = $false; Enabled = $true }
        )

        $result = Save-GtnhBaseProfile -Path $basePath -Rules $rules -BackupDirectory $baseBackups
        Assert-True ([IO.File]::Exists($result.BackupPath)) 'Перед сохранением базы должна создаваться резервная копия.'
        Assert-Equal 1 @(Get-ChildItem -LiteralPath $baseBackups -File).Count
        $backup = Read-GtnhProfile -Path $result.BackupPath
        Assert-Equal 2 @($backup.Rules).Count
        Assert-Equal 'Старое A' $backup.Rules[0].Title
        Assert-Equal $false $backup.Rules[1].Enabled

        $active = Read-GtnhProfile -Path $basePath
        Assert-Equal 2 $active.EnabledRuleCount
        Assert-Equal 'Новое A' $active.Rules[0].Title
        Assert-Equal '*.txt' $active.Rules[0].Include[0]
        Assert-Equal 'skip-*' $active.Rules[0].Exclude[0]
        Assert-Equal 'new/b.txt' $active.Rules[1].Destination
        Assert-Equal 'add' $active.Rules[1].Mode
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $a.Profiles -Force -File | Where-Object { $_.Name.EndsWith('.tmp') }).Count

        $derived = Read-GtnhProfile -Path $derivedPath
        Assert-Equal 3 @($derived.Rules).Count
        Assert-Equal 'base' $derived.Rules[0].Origin
        Assert-Equal 'base-new' $derived.Rules[1].Id
        Assert-Equal 'base' $derived.Rules[1].Origin
        Assert-Equal 'custom' $derived.Rules[2].Origin
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $derivedPath
        Assert-Equal $false $plan.HasErrors
        Assert-Equal 1 $plan.CountReplace
        Assert-Equal 2 $plan.CountAdd
        $null = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 'new-a' (Read-TestFile $targetA)
        Assert-Equal 'new-b' (Read-TestFile (Join-Path $a.Tgt 'new\b.txt'))
        Assert-Equal 'custom-data' (Read-TestFile (Join-Path $a.Tgt 'config\custom.dat'))
        $lastRun = @(Get-GtnhHistory -BackupRoot $a.Backups)[0]
        Assert-Equal 'base' @($lastRun.operations | Where-Object { $_.ruleId -eq 'base-new' })[0].ruleOrigin
    }

    Test-Case 'сравнение и сводка считают правила, а файлы внутри папок сворачивают в одно правило' {
        $a = New-TestArea 'rule-level-summary'
        $null = Write-TestFile $a.Src 'folder-new/a.txt' 'new-a'
        $null = Write-TestFile $a.Src 'folder-new/sub/b.txt' 'new-b'
        $null = Write-TestFile $a.Src 'folder-mix/same.txt' 'same'
        $null = Write-TestFile $a.Src 'folder-mix/changed.txt' 'source-changed'
        $null = Write-TestFile $a.Src 'folder-mix/new.txt' 'new-in-folder'
        $null = Write-TestFile $a.Tgt 'folder-mix/same.txt' 'same'
        $null = Write-TestFile $a.Tgt 'folder-mix/changed.txt' 'target-old'
        $null = Write-TestFile $a.Src 'single.txt' 'identical'
        $null = Write-TestFile $a.Tgt 'single.txt' 'identical'
        $null = Write-TestFile $a.Src 'folder-existing/only.txt' 'source'
        $null = Write-TestFile $a.Tgt 'folder-existing/only.txt' 'target'
        $profilePath = Write-TestProfile $a @(
            [ordered]@{ id = 'rule-add'; title = 'Новая папка'; source = 'folder-new'; destination = 'folder-new'; mode = 'replace' },
            [ordered]@{ id = 'rule-mix'; title = 'Смешанная папка'; source = 'folder-mix'; destination = 'folder-mix'; mode = 'replace' },
            [ordered]@{ id = 'rule-same'; title = 'Один совпадающий файл'; source = 'single.txt'; destination = 'single.txt'; mode = 'replace' },
            [ordered]@{ id = 'rule-missing'; title = 'Нет необязательного источника'; source = 'missing-optional'; destination = 'missing-optional'; mode = 'replace'; required = $false },
            [ordered]@{ id = 'rule-skip'; title = 'Только недостающие файлы'; source = 'folder-existing'; destination = 'folder-existing'; mode = 'add' }
        ) -Name 'Проверка правил'
        $plan = New-GtnhPlan -SourceRoot $a.Src -TargetRoot $a.Tgt -ProfilePath $profilePath
        Assert-Equal $false $plan.HasErrors

        Assert-Equal 5 @($plan.RuleResults).Count
        Assert-Equal 1 $plan.RuleCountAdd
        Assert-Equal 1 $plan.RuleCountReplace
        Assert-Equal 2 $plan.RuleCountSkip
        Assert-Equal 1 $plan.RuleCountUnchanged
        Assert-Equal 0 $plan.RuleErrorCount
        Assert-Equal 2 $plan.ExecutableRuleCount
        Assert-Equal 5 ($plan.RuleCountAdd + $plan.RuleCountReplace + $plan.RuleCountSkip + $plan.RuleCountUnchanged + $plan.RuleErrorCount)

        $folderAdd = @($plan.RuleResults | Where-Object RuleId -eq 'rule-add')[0]
        Assert-Equal 'add' $folderAdd.Action
        Assert-Equal 'Добавить' $folderAdd.ActionLabel
        Assert-Equal 2 $folderAdd.FileCount
        Assert-Equal 2 $folderAdd.CountAdd
        Assert-Equal 3 $plan.CountAdd 'Файловый счётчик по-прежнему нужен движку для выполнения.'
        $folderMix = @($plan.RuleResults | Where-Object RuleId -eq 'rule-mix')[0]
        Assert-Equal 'replace' $folderMix.Action
        Assert-Equal 'Добавить и заменить' $folderMix.ActionLabel
        Assert-Equal 3 $folderMix.FileCount
        Assert-Equal 1 $folderMix.CountAdd
        Assert-Equal 1 $folderMix.CountReplace
        Assert-Equal 1 $folderMix.CountUnchanged
        $same = @($plan.RuleResults | Where-Object RuleId -eq 'rule-same')[0]
        Assert-Equal 'unchanged' $same.Action
        Assert-Equal 'Без изменений' $same.ActionLabel 'Файлы уже одинаковы — действие не требуется.'
        $missing = @($plan.RuleResults | Where-Object RuleId -eq 'rule-missing')[0]
        Assert-Equal 'skip' $missing.Action
        Assert-Equal 0 $missing.FileCount
        Assert-Equal 0 $missing.WarningCount 'Пустой необязательный источник пропускается без предупреждения.'
        $skipped = @($plan.RuleResults | Where-Object RuleId -eq 'rule-skip')[0]
        Assert-Equal 'skip' $skipped.Action
        Assert-Equal 1 $skipped.CountSkip

        $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $a.Backups
        Assert-Equal 3 $result.Added 'Файловый результат сохранён для журнала.'
        Assert-Equal 1 $result.Replaced
        Assert-Equal 2 $result.RulesChanged
        Assert-Equal 1 $result.RulesAdded
        Assert-Equal 1 $result.RulesReplaced
    }

    Test-Case 'редактор базы не сохраняет конфликтующие, пустые или небезопасные правила' {
        $a = New-TestArea 'base-editor-invalid'
        $basePath = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'base-a'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' },
            [ordered]@{ id = 'base-b'; source = 'b.txt'; destination = 'b.txt'; mode = 'replace' }
        )
        $before = Read-TestFile $basePath
        $baseBackups = Join-Path $a.Path 'base-backups'
        $baseRules = @((Read-GtnhProfile -Path $basePath).Rules)
        $duplicate = @(
            $baseRules[0],
            [pscustomobject]@{ Id = $baseRules[1].Id; Title = $baseRules[1].Title; Source = 'b.txt'; Destination = 'A.TXT'; Mode = 'replace'; Include = @(); Exclude = @(); Required = $true; Enabled = $true }
        )
        $null = Assert-Throws { Save-GtnhBaseProfile -Path $basePath -Rules $duplicate -BackupDirectory $baseBackups } 'уже используется'

        $disabled = New-Object System.Collections.Generic.List[object]
        foreach ($rule in $baseRules) {
            $disabled.Add([pscustomobject]@{ Id = $rule.Id; Title = $rule.Title; Source = $rule.Source; Destination = $rule.Destination; Mode = $rule.Mode; Include = @($rule.Include); Exclude = @($rule.Exclude); Required = $rule.Required; Enabled = $false })
        }
        $null = Assert-Throws { Save-GtnhBaseProfile -Path $basePath -Rules $disabled.ToArray() -BackupDirectory $baseBackups } 'включённого правила'

        $unsafe = @(
            [pscustomobject]@{ Id = 'base-a'; Title = 'bad'; Source = '../outside.txt'; Destination = 'a.txt'; Mode = 'replace'; Include = @(); Exclude = @(); Required = $true; Enabled = $true }
        )
        $null = Assert-Throws { Save-GtnhBaseProfile -Path $basePath -Rules $unsafe -BackupDirectory $baseBackups } 'выше'
        Assert-Equal $before (Read-TestFile $basePath) 'Ошибочное сохранение не должно менять рабочий профиль.'
        Assert-True (-not [IO.Directory]::Exists($baseBackups)) 'При ошибке валидации резервная копия не создаётся.'
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $a.Profiles -Force -File | Where-Object { $_.Name.EndsWith('.tmp') }).Count
    }

    Test-Case 'сброс базы возвращает эталон и сохраняет резервную копию изменённой базы' {
        $a = New-TestArea 'base-editor-reset'
        $stockDir = Join-Path $a.Profiles 'defaults'
        [void][IO.Directory]::CreateDirectory($stockDir)
        $stockPath = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'stock-a'; title = 'Эталон A'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        ) -File 'defaults\wiki-default.profile.json'
        $basePath = Write-TestBaseProfile $a @(
            [ordered]@{ id = 'stock-a'; title = 'Эталон A'; source = 'a.txt'; destination = 'a.txt'; mode = 'replace' }
        )
        $changedRules = @(
            [pscustomobject]@{ Id = 'edited'; Title = 'Моё правило'; Source = 'b.txt'; Destination = 'b.txt'; Mode = 'add'; Include = @(); Exclude = @(); Required = $false; Enabled = $true }
        )
        $baseBackups = Join-Path $a.Path 'base-backups'
        $changed = Save-GtnhBaseProfile -Path $basePath -Rules $changedRules -BackupDirectory $baseBackups
        Assert-Equal 'edited' (Read-GtnhProfile -Path $basePath).Rules[0].Id

        $reset = Reset-GtnhBaseProfile -Path $basePath -StockPath $stockPath -BackupDirectory $baseBackups
        $restored = Read-GtnhProfile -Path $basePath
        Assert-Equal 1 @($restored.Rules).Count
        Assert-Equal 'stock-a' $restored.Rules[0].Id
        Assert-Equal 'replace' $restored.Rules[0].Mode
        $lastBackup = Read-GtnhProfile -Path $reset.BackupPath
        Assert-Equal 'edited' $lastBackup.Rules[0].Id
        Assert-Equal 2 @(Get-ChildItem -LiteralPath $baseBackups -File).Count
        Assert-True ($reset.BackupPath -ne $changed.BackupPath)
    }

    Test-Case 'встроенный профиль wiki default покрывает wiki-список и не копирует config или mods целиком' {
        $recommendedPath = Join-Path $ProjectRoot 'profiles\defaults\wiki-default.profile.json'
        $profile = Read-GtnhProfile -Path $recommendedPath
        Assert-Equal 'wiki default' $profile.Name
        Assert-Equal 16 $profile.EnabledRuleCount
        Assert-Equal 16 @($profile.Rules).Count
        $enabled = @($profile.Rules | Where-Object { $_.Enabled })
        $enabledSources = @($enabled | ForEach-Object { $_.Source })
        Assert-Equal 0 @($profile.Rules | Where-Object { -not $_.Enabled }).Count 'В базе не должно быть выключенных правил.'
        foreach ($rule in @($profile.Rules)) {
            Assert-Equal ([string]$rule.Source) ([string]$rule.Destination) "Правило базы $($rule.Id) должно переноситься по тому же пути."
            Assert-Equal 'replace' ([string]$rule.Mode)
            Assert-Equal $false ([bool]$rule.Required)
            Assert-Equal $true ([bool]$rule.Enabled)
        }
        foreach ($expected in @(
            'config/vendingmachine/favourites', 'config/shaders.properties', 'ESM', 'journeymap',
            'resourcepacks', 'saves', 'schematics', 'screenshots', 'shaderpacks', 'TCNodeTracker',
            'visualprospecting', 'BotaniaVars.dat', 'localconfig.cfg', 'options.txt', 'optionsnf.txt', 'servers.dat'
        )) {
            Assert-True ($enabledSources -contains $expected) "В профиле wiki default нет правила для $expected."
        }
        Assert-True ($enabledSources -notcontains 'config') 'Нельзя копировать весь config.'
        Assert-True ($enabledSources -notcontains 'mods') 'Нельзя копировать весь mods.'
        Assert-True ($enabledSources -notcontains 'serverutilities') 'Необязательный serverutilities не должен входить в стандартную базу.'
        Assert-True ($enabledSources -notcontains 'backups') 'Старые backups не должны входить в стандартную базу.'
        $active = @(Get-GtnhProfiles -ProfileDirectory (Join-Path $ProjectRoot 'profiles') | Where-Object { $_.Valid })
        Assert-True (@($active | Where-Object { $_.FileName -eq 'wiki-default.profile.json' }).Count -eq 1)
        Assert-True ([IO.File]::Exists((Join-Path $ProjectRoot 'profiles\wiki-default.profile.json'))) 'Рабочая база должна находиться рядом с пользовательскими профилями.'
    }

    Test-Case 'иконка правила выбирается по типу источника: файл или папка' {
        $a = New-TestArea 'rule-icon-kind'
        $null = Write-TestFile $a.Src 'options.txt' 'x'
        [void][IO.Directory]::CreateDirectory((Join-Path $a.Src 'saves'))
        Assert-Equal $false (Test-GtnhRuleSourceIsDirectory -SourceRoot $a.Src -Source 'options.txt')
        Assert-Equal $true (Test-GtnhRuleSourceIsDirectory -SourceRoot $a.Src -Source 'saves')
        Assert-Equal $true (Test-GtnhRuleSourceIsDirectory -SourceRoot $a.Src -Source '.')
        Assert-Equal $false (Test-GtnhRuleSourceIsDirectory -SourceRoot $a.Src -Source 'mods/*.jar')
        Assert-Equal $true (Test-GtnhRuleSourceIsDirectory -SourceRoot $a.Src -Source 'missing-folder')
        Assert-Equal $false (Test-GtnhRuleSourceIsDirectory -SourceRoot $a.Src -Source 'missing-file.jar')
    }

    Test-Case 'правило из редактора всегда переносится по тому же пути с заменой и включено' {
        . (Join-Path $ProjectRoot 'src\GtnhMigrator.CustomUi.ps1')
        $legacy = [pscustomobject]@{
            Id = 'my-old'; Title = 'Старое имя'; Source = 'mods\extra.jar'; Destination = 'old\extra.jar'
            Mode = 'add'; Include = @('*.jar'); Exclude = @('skip-*'); Required = $true; Enabled = $false; Origin = 'custom'
        }
        $rule = ConvertTo-CustomAdditionRule -Rule $legacy
        Assert-Equal 'mods/extra.jar' $rule.Source
        Assert-Equal 'mods/extra.jar' $rule.Destination
        Assert-Equal 'mods/extra.jar' $rule.Title
        Assert-Equal 'replace' $rule.Mode
        Assert-Equal $false $rule.Required
        Assert-Equal $true $rule.Enabled
        Assert-Equal 'custom' $rule.Origin
        Assert-Equal '*.jar' @($rule.Include)[0]
        Assert-Equal 'skip-*' @($rule.Exclude)[0]
        $glob = [pscustomobject]@{
            Id = 'my-glob'; Title = 'Шаблон'; Source = 'mods/*.jar'; Destination = 'mods'
            Mode = 'add'; Include = @(); Exclude = @(); Required = $true; Enabled = $false; Origin = 'custom'
        }
        $kept = ConvertTo-CustomAdditionRule -Rule $glob
        Assert-True ([object]::ReferenceEquals($glob, $kept)) 'Правило с шаблоном нельзя молча превратить в перенос по тому же пути.'
    }

    Test-Case 'правило базы из редактора тоже приводится к одному пути и режиму замены' {
        . (Join-Path $ProjectRoot 'src\GtnhMigrator.CustomUi.ps1')
        $legacy = [pscustomobject]@{
            Id = 'base-old'; Title = 'Старое friendly-название'; Source = 'saves'; Destination = 'old\saves'
            Mode = 'add'; Include = @(); Exclude = @(); Required = $true; Enabled = $false; Origin = 'profile'
        }
        $rule = ConvertTo-CustomAdditionRule -Rule $legacy -PreserveTitle
        Assert-Equal 'saves' $rule.Source
        Assert-Equal 'saves' $rule.Destination
        Assert-Equal 'Старое friendly-название' $rule.Title 'Понятное название правила базы сохраняется.'
        Assert-Equal 'replace' $rule.Mode
        Assert-Equal $false $rule.Required
        Assert-Equal $true $rule.Enabled
        Assert-Equal 'profile' $rule.Origin
        $autoNamed = [pscustomobject]@{
            Id = 'base-new'; Title = 'mods\my.jar'; Source = 'mods\my.jar'; Destination = 'mods\my.jar'
            Mode = 'replace'; Include = @(); Exclude = @(); Required = $false; Enabled = $true; Origin = 'profile'
        }
        $normalized = ConvertTo-CustomAdditionRule -Rule $autoNamed -PreserveTitle
        Assert-Equal 'mods/my.jar' $normalized.Title
        Assert-Equal 'mods/my.jar' $normalized.Source
        Assert-Equal 'mods/my.jar' $normalized.Destination
    }

    Test-Case 'локализация переключает ru_RU и en_US, включая динамические строки' {
        $originalLanguage = Get-GtnhLanguage
        try {
            Set-GtnhLanguage 'en-US'
            Assert-Equal 'en_US' (Get-GtnhLanguage)
            Assert-Equal 'Done' (Get-GtnhText 'Готово')
            Assert-Equal 'The new instance uses the same path. Missing folders are created automatically.' (Get-GtnhText 'В новом инстансе — тот же путь. Недостающие папки создаются автоматически.')
            Assert-Equal 'Save this path?' (Get-GtnhText 'Сохранить этот путь?')
            Assert-Equal 'Rules: 16 · compared by rules' (Get-GtnhText 'Правил: 16 · сравнение по правилам')
            Assert-Equal 'Add' (Get-GtnhText 'Добавить')
            Assert-Equal '1.5 KB' (Format-GtnhSize 1536)
            $issue = [pscustomobject]@{
                Kind = 'OptionalSourceMissing'; Severity = 'Warning'; RuleId = 'worlds-and-nei'; Path = 'saves'
                Message = 'Необязательный источник не найден — правило пропущено: Не найдена папка «saves».'
            }
            Assert-Equal 'Optional source "saves" was not found or is empty; rule skipped.' (Get-GtnhIssueText -Issue $issue)
            Set-GtnhLanguage 'ru_RU'
            Assert-Equal 'ru_RU' (Get-GtnhLanguage)
            Assert-Equal 'Готово' (Get-GtnhText 'Готово')
            Assert-Equal 'Правил: 16 · сравнение по правилам' (Get-GtnhText 'Правил: 16 · сравнение по правилам')
            $null = Assert-Throws { Set-GtnhLanguage 'de_DE' } 'ru_RU|en_US'
        } finally {
            Set-GtnhLanguage $originalLanguage
        }
    }

    Test-Case 'английский и русский каталоги имеют одинаковые ключи и корректные шаблоны' {
        $localeDirectory = Join-Path $ProjectRoot 'src\locales'
        $en = [IO.File]::ReadAllText((Join-Path $localeDirectory 'en_US.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
        $ru = [IO.File]::ReadAllText((Join-Path $localeDirectory 'ru_RU.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
        $enKeys = @($en.exact | ForEach-Object { [string]$_.source })
        $ruKeys = @($ru.exact | ForEach-Object { [string]$_.source })
        Assert-Equal $enKeys.Count $ruKeys.Count
        foreach ($key in $enKeys) { Assert-True (@($ruKeys | Where-Object { $_ -ceq $key }).Count -eq 1) "В ru_RU нет ключа: $key" }
        foreach ($entry in @($en.exact)) { Assert-True (-not [string]::IsNullOrWhiteSpace([string]$entry.target)) "Пустой перевод: $($entry.source)" }
        foreach ($entry in @($en.patterns)) { $null = [regex]::new([string]$entry.pattern); Assert-True (-not [string]::IsNullOrWhiteSpace([string]$entry.replacement)) }
        Assert-Equal 'en_US' $en.locale
        Assert-Equal 'ru_RU' $ru.locale
    }
} finally {
    if (Test-Path -LiteralPath $script:TestRoot) {
        Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host ("Пройдено: {0}; ошибок: {1}" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) {
    Write-Host 'Неуспешные тесты:'
    foreach ($failure in $script:Failures) { Write-Host (" - " + $failure) -ForegroundColor Red }
    exit 1
}
exit 0
