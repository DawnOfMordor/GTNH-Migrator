<#
.SYNOPSIS
    Консольный режим GTNH Migrator.

.DESCRIPTION
    Plan    — только показать план и проблемы, ничего не записывая.
    Apply   — построить план и выполнить миграцию (с подтверждением или -Yes).
    Rollback — откатить последнюю активную миграцию выбранного инстанса
               или конкретный запуск, указанный в -RunDirectory.
    History — показать журнал резервных копий.

.EXAMPLE
    .\Invoke-GtnhMigration.ps1 Plan -SourceRoot 'D:\GTNH old' -TargetRoot 'D:\GTNH new' -ProfilePath '.\profiles\my.profile.json'

.EXAMPLE
    .\Invoke-GtnhMigration.ps1 Apply -SourceRoot 'D:\GTNH old' -TargetRoot 'D:\GTNH new' -ProfilePath '.\profiles\my.profile.json'

.EXAMPLE
    .\Invoke-GtnhMigration.ps1 Rollback -TargetRoot 'D:\GTNH new'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('Plan', 'Apply', 'Rollback', 'History')]
    [string]$Action,
    [string]$SourceRoot,
    [string]$TargetRoot,
    [string]$ProfilePath,
    [string]$RunDirectory,
    [string]$BackupRoot,
    [string]$Language = 'ru_RU',
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
$modulePath = Join-Path $PSScriptRoot 'src\GtnhMigrator.Core.psm1'
Import-Module $modulePath -Force
try { Set-GtnhLanguage $Language } catch { throw "Unsupported language: $Language. Available: ru_RU and en_US." }
if ([string]::IsNullOrWhiteSpace($BackupRoot)) {
    $BackupRoot = Get-GtnhDefaultBackupRoot -AppRoot $PSScriptRoot
}

function Write-Head {
    param([string]$Text)
    Write-Host ''
    Write-Host $Text -ForegroundColor Cyan
    Write-Host ('─' * [Math]::Max(8, $Text.Length)) -ForegroundColor DarkGray
}

function Show-Plan {
    param($Plan)
    Write-Host (Get-GtnhText 'Профиль: {0}' -Arguments @([string]$Plan.ProfileName))
    Write-Host (Get-GtnhText 'Источник: {0}' -Arguments @([string]$Plan.SourceRoot))
    Write-Host (Get-GtnhText 'Назначение: {0}' -Arguments @([string]$Plan.TargetRoot))
    Write-Host (Get-GtnhText 'Правил: {0}   Добавить: {1}   Заменить: {2}   Пропустить: {3}   Без изменений: {4}   С ошибками: {5}   Предупреждений: {6}' -Arguments @($Plan.ProfileRuleCount, $Plan.RuleCountAdd, $Plan.RuleCountReplace, $Plan.RuleCountSkip, $Plan.RuleCountUnchanged, $Plan.RuleErrorCount, $Plan.WarningCount))
    Write-Host (Get-GtnhText 'Объём копирования: {0}   Резервная копия заменяемых файлов: {1}' -Arguments @((Format-GtnhSize ([long]$Plan.BytesToCopy)), (Format-GtnhSize ([long]$Plan.BytesToBackup))))
    if ([int]$Plan.CustomRuleCount -gt 0) {
        Write-Host (Get-GtnhText 'Моих добавок включено: {0}; база: {1} правил' -Arguments @($Plan.CustomRuleCount, $Plan.BaseRuleCount))
    }

    $comparedRules = @($Plan.RuleResults | Where-Object { $_.Action -ne 'skip' -and $_.Action -ne 'error' })
    if ($comparedRules.Count -gt 0) {
        Write-Head (Get-GtnhText 'Правила ({0})' -Arguments @($comparedRules.Count))
        $actionHeader = Get-GtnhText 'Действие'
        $ruleHeader = Get-GtnhText 'Правило'
        $sourceHeader = Get-GtnhText 'Откуда'
        $destinationHeader = Get-GtnhText 'Куда'
        $modeHeader = Get-GtnhText 'Режим'
        $rows = @($comparedRules | ForEach-Object {
            $row = [ordered]@{}
            $row[$actionHeader] = Get-GtnhText ([string]$_.ActionLabel)
            $row[$ruleHeader] = Get-GtnhText ([string]$_.RuleTitle)
            $row[$sourceHeader] = if ([string]::IsNullOrEmpty([string]$_.Source)) { '.' } else { $_.Source }
            $row[$destinationHeader] = if ([string]::IsNullOrEmpty([string]$_.Destination)) { '.' } else { $_.Destination }
            $row[$modeHeader] = Get-GtnhText $(if ($_.Mode -eq 'add') { 'Только отсутствующие' } else { 'Заменить одноимённые' })
            [pscustomobject]$row
        })
        $rows | Format-Table -AutoSize | Out-String -Width 240 | Write-Host
    }
    if (@($Plan.Issues).Count -gt 0) {
        Write-Head (Get-GtnhText 'Ошибки и предупреждения ({0})' -Arguments @(@($Plan.Issues).Count))
        foreach ($issue in @($Plan.Issues)) {
            $color = if ($issue.Severity -eq 'Error') { 'Red' } else { 'Yellow' }
            $path = if ([string]::IsNullOrWhiteSpace([string]$issue.Path)) { '' } else { " [$($issue.Path)]" }
            $severity = [string]$issue.Severity
            if ((Get-GtnhLanguage) -eq 'ru_RU') { $severity = if ($severity -eq 'Error') { 'Ошибка' } else { 'Предупреждение' } }
            Write-Host ("{0}{1}: {2}" -f $severity, $path, (Get-GtnhIssueText -Issue $issue)) -ForegroundColor $color
        }
    }
    if ($Plan.ErrorCount -eq 0 -and $Plan.ExecutableRuleCount -gt 0) {
        Write-Host ''
        Write-Host (Get-GtnhText 'Будет затронуто правил: {0}.' -Arguments @($Plan.ExecutableRuleCount)) -ForegroundColor Green
    } elseif ($Plan.ErrorCount -eq 0) {
        Write-Host ''
        Write-Host (Get-GtnhText 'Изменений нет: добавлять или заменять нечего.') -ForegroundColor Green
    } else {
        Write-Host ''
        Write-Host (Get-GtnhText 'План содержит ошибки — выполнение заблокировано.') -ForegroundColor Red
    }
}

function Confirm-Action {
    param([string]$Prompt)
    if ($Yes) { return $true }
    $answer = Read-Host ($Prompt + ' [y/N]')
    return ($answer -match '^(y|yes|д|да)$')
}

function Assert-PlanArguments {
    if ([string]::IsNullOrWhiteSpace($SourceRoot) -or [string]::IsNullOrWhiteSpace($TargetRoot) -or [string]::IsNullOrWhiteSpace($ProfilePath)) {
        throw 'Для Plan/Apply нужны параметры -SourceRoot, -TargetRoot и -ProfilePath.'
    }
}

function Get-PlanForCli {
    Assert-PlanArguments
    $plan = New-GtnhPlan -SourceRoot $SourceRoot -TargetRoot $TargetRoot -ProfilePath $ProfilePath
    $isBase = [string]::Equals([IO.Path]::GetFileName([string]$plan.ProfilePath), 'wiki-default.profile.json', [StringComparison]::OrdinalIgnoreCase)
    if ([string]::IsNullOrWhiteSpace([string]$plan.Extends) -and -not $isBase) {
        throw 'Пользовательский профиль должен расширять wiki-default (поле "extends" в JSON).'
    }
    return $plan
}

try {
    switch ($Action) {
        'Plan' {
            $plan = Get-PlanForCli
            Show-Plan $plan
            if ($plan.HasErrors) { exit 2 }
            exit 0
        }
        'Apply' {
            $plan = Get-PlanForCli
            Show-Plan $plan
            if ($plan.HasErrors) { exit 2 }
            if ($plan.ExecutableRuleCount -eq 0) { exit 0 }
            if (-not (Confirm-Action (Get-GtnhText 'Выполнить миграцию?'))) {
                Write-Host (Get-GtnhText 'Отменено пользователем.') -ForegroundColor Yellow
                exit 0
            }
            Write-Host ''
            Write-Host (Get-GtnhText 'Выполняется миграция…') -ForegroundColor Cyan
            $result = Invoke-GtnhMigration -Plan $plan -BackupRoot $BackupRoot
            if ($result.NoChanges) {
                Write-Host (Get-GtnhText 'Изменений нет.') -ForegroundColor Green
                exit 0
            }
            Write-Head (Get-GtnhText 'Миграция завершена')
            Write-Host (Get-GtnhText 'Затронуто правил: {0}' -Arguments @($result.RulesChanged))
            Write-Host (Get-GtnhText 'Скопировано: {0}' -Arguments @((Format-GtnhSize ([long]$result.BytesCopied))))
            Write-Host (Get-GtnhText 'Резервная копия: {0}' -Arguments @($result.RunDirectory))
            Write-Host (Get-GtnhText 'Для отката: .\Invoke-GtnhMigration.ps1 Rollback -RunDirectory "<папка резервной копии>"') -ForegroundColor DarkGray
            exit 0
        }
        'Rollback' {
            if ([string]::IsNullOrWhiteSpace($RunDirectory)) {
                if ([string]::IsNullOrWhiteSpace($TargetRoot)) {
                    throw 'Для Rollback нужен -TargetRoot (последняя активная миграция) или -RunDirectory.'
                }
                $run = Get-GtnhLatestActiveRun -BackupRoot $BackupRoot -TargetRoot $TargetRoot
                if ($null -eq $run) {
                    Write-Host (Get-GtnhText 'Для этого целевого инстанса нет активной миграции для отката.') -ForegroundColor Yellow
                    exit 1
                }
                $RunDirectory = [string]$run.RunDirectory
                Write-Host (Get-GtnhText 'Найдена последняя активная миграция: {0} ({1})' -Arguments @($run.runId, $run.StatusLabel))
            }
            if (-not (Confirm-Action (Get-GtnhText 'Откатить миграцию из {0}?' -Arguments @($RunDirectory)))) {
                Write-Host (Get-GtnhText 'Отменено пользователем.') -ForegroundColor Yellow
                exit 0
            }
            Write-Host (Get-GtnhText 'Выполняется откат…') -ForegroundColor Cyan
            $result = Invoke-GtnhRollback -RunDirectory $RunDirectory
            Write-Head (Get-GtnhText 'Откат завершён')
            Write-Host (Get-GtnhText 'Восстановлено файлов: {0}' -Arguments @($result.Restored))
            Write-Host (Get-GtnhText 'Удалено добавленных файлов: {0}' -Arguments @($result.Removed))
            if (@($result.LeftoverDirectories).Count -gt 0) {
                Write-Host (Get-GtnhText 'Непустые созданные папки оставлены: {0}' -Arguments @((@($result.LeftoverDirectories) -join ', '))) -ForegroundColor Yellow
            }
            exit 0
        }
        'History' {
            $runs = @(Get-GtnhHistory -BackupRoot $BackupRoot)
            if (-not [string]::IsNullOrWhiteSpace($TargetRoot)) {
                $targetFull = ConvertTo-GtnhFullPath $TargetRoot
                $runs = @($runs | Where-Object { [string]::Equals([string]$_.targetRoot, $targetFull, [StringComparison]::OrdinalIgnoreCase) })
            }
            if ($runs.Count -eq 0) {
                Write-Host (Get-GtnhText 'Записей о миграциях нет.') -ForegroundColor Yellow
                exit 0
            }
            Write-Head (Get-GtnhText 'История миграций ({0})' -Arguments @($runs.Count))
            foreach ($run in $runs) {
                $createdLocal = [DateTime]::Parse([string]$run.createdAtUtc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime().ToString('dd.MM.yyyy HH:mm:ss')
                $state = if ($run.IsActive) { Get-GtnhText 'АКТИВНА' } else { Get-GtnhText 'неактивна' }
                Write-Host ("{0}  [{1}]  {2}" -f $createdLocal, (Get-GtnhText ([string]$run.StatusLabel)), $state) -ForegroundColor $(if ($run.IsActive) { 'Green' } else { 'DarkGray' })
                Write-Host (Get-GtnhText '  Профиль: {0}   Цель: {1}' -Arguments @($run.profileName, $run.targetRoot))
                Write-Host (Get-GtnhText '  Резервная копия: {0}' -Arguments @($run.RunDirectory))
            }
            exit 0
        }
    }
} catch {
    Write-Host ''
    Write-Host (Get-GtnhText 'Ошибка: {0}' -Arguments @([string]$_.Exception.Message)) -ForegroundColor Red
    exit 1
}
