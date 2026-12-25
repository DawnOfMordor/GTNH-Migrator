# Shared rule editor for "Уникальные правила" (a derived profile) and the wiki-default base.
# Derived profiles still store only unique rules and cannot override the base. The base
# has its own explicit editor and is saved only after confirmation in that window.

function Get-ProfileEditorTitle {
    if ($null -ne $script:CustomEditor -and $script:CustomEditor.Kind -eq 'base') { return 'База wiki default' }
    return 'Уникальные правила'
}

function Show-CustomEditorMessage {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [string]$Title = '',
        [Windows.MessageBoxImage]$Image = [Windows.MessageBoxImage]::Information
    )
    if ([string]::IsNullOrWhiteSpace($Title)) { $Title = Get-ProfileEditorTitle }
    $owner = if ($null -ne $script:CustomEditor) { $script:CustomEditor.Window } else { $script:Window }
    [void][Windows.MessageBox]::Show($owner, (Get-GtnhText $Text), (Get-GtnhText $Title), [Windows.MessageBoxButton]::OK, $Image)
}

function Confirm-CustomEditor {
    param([Parameter(Mandatory = $true)][string]$Text, [string]$Title = '')
    if ([string]::IsNullOrWhiteSpace($Title)) { $Title = Get-ProfileEditorTitle }
    $owner = if ($null -ne $script:CustomEditor) { $script:CustomEditor.Window } else { $script:Window }
    $answer = [Windows.MessageBox]::Show($owner, (Get-GtnhText $Text), (Get-GtnhText $Title), [Windows.MessageBoxButton]::YesNo, [Windows.MessageBoxImage]::Question, [Windows.MessageBoxResult]::No)
    return ($answer -eq [Windows.MessageBoxResult]::Yes)
}

function Get-CustomRuleModeLabel {
    param([string]$Mode)
    if ($Mode -eq 'add') { return (Get-GtnhText 'Только добавить') }
    return (Get-GtnhText 'Заменить')
}

function New-CustomUiRule {
    param(
        [string]$Id,
        [string]$Title,
        [string]$Source,
        [string]$Destination,
        [string]$Mode = 'replace',
        [bool]$Required = $false,
        [bool]$Enabled = $true
    )
    return [pscustomobject]@{
        Id          = $Id
        Title       = $Title
        Source      = $Source
        Destination = $Destination
        Mode        = $Mode
        Include     = @()
        Exclude     = @()
        Required    = $Required
        Enabled     = $Enabled
        Origin      = 'custom'
    }
}

function ConvertTo-CustomAdditionRule {
    param(
        [Parameter(Mandatory = $true)]$Rule,
        [switch]$PreserveTitle
    )
    $path = [string]$Rule.Source
    try { $path = ConvertTo-SafeGtnhRelativePath -Value $path -Label 'Путь' } catch { return $Rule }
    if ([string]::IsNullOrEmpty($path)) { return $Rule }
    $title = [string]$Rule.Title
    if (-not $PreserveTitle -or [string]::IsNullOrWhiteSpace($title) -or
        [string]::Equals($title, [string]$Rule.Source, [StringComparison]::Ordinal) -or
        [string]::Equals($title, $path, [StringComparison]::Ordinal)) {
        $title = $path
    }
    return [pscustomobject]@{
        Id          = [string]$Rule.Id
        Title       = $title
        Source      = $path
        Destination = $path
        Mode        = 'replace'
        Include     = @($Rule.Include)
        Exclude     = @($Rule.Exclude)
        Required    = $false
        Enabled     = $true
        Origin      = if ([string]$Rule.Origin -eq 'profile') { 'profile' } else { 'custom' }
    }
}

function Get-CustomSourceRoot {
    $raw = $script:Ui.SourceBox.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($raw)) {
        Show-CustomEditorMessage 'Сначала укажите старый инстанс в главном окне.' 'Нужен старый инстанс' ([Windows.MessageBoxImage]::Information)
        return $null
    }
    try { $root = ConvertTo-GtnhFullPath $raw } catch {
        Show-CustomEditorMessage ("Неверный путь:`n" + $_.Exception.Message) 'Старый инстанс' ([Windows.MessageBoxImage]::Warning)
        return $null
    }
    if ((Get-GtnhPathKind $root) -ne 'Directory') {
        Show-CustomEditorMessage "Старый инстанс не найден:`n$root" 'Старый инстанс' ([Windows.MessageBoxImage]::Warning)
        return $null
    }
    return $root
}

function Get-CustomRelativePath {
    param([string]$SourceRoot, [string]$SelectedFull)
    $full = ConvertTo-GtnhFullPath $SelectedFull
    $rootFull = ConvertTo-GtnhFullPath $SourceRoot
    if ([string]::Equals($full, $rootFull, [StringComparison]::OrdinalIgnoreCase)) { return '.' }
    $prefix = $rootFull
    if (-not $prefix.EndsWith('\')) { $prefix += '\' }
    if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Путь вне старого инстанса:`n$full"
    }
    $rel = $full.Substring($prefix.Length).Replace('\', '/')
    $normalized = ConvertTo-SafeGtnhRelativePath -Value $rel -Label 'Путь' -AllowEmpty
    if ($normalized -eq '') { return '.' }
    return $normalized
}

function New-CustomRuleId {
    param([string[]]$AdditionalUsed = @())
    $used = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    if ($null -ne $script:CustomEditor) {
        foreach ($rule in $script:CustomEditor.Rules.ToArray()) { [void]$used.Add([string]$rule.Id) }
    }
    foreach ($id in @($AdditionalUsed)) { if (-not [string]::IsNullOrWhiteSpace($id)) { [void]$used.Add([string]$id) } }
    $number = 1
    $prefix = if ($null -ne $script:CustomEditor -and $script:CustomEditor.Kind -eq 'base') { 'base' } else { 'my' }
    do {
        $id = "$prefix-{0:D3}" -f $number
        $number++
    } while ($used.Contains($id))
    return $id
}

function Test-CustomAdditionOverlapsBase {
    param([string]$Relative)
    if ($Relative -eq '.') { return $true }
    foreach ($rule in @($script:CustomEditor.BaseRules)) {
        $src = [string]$rule.Source
        if ([string]::IsNullOrEmpty($src)) { return $true }
        $globIndex = $src.IndexOfAny([char[]]@('*', '?'))
        if ($globIndex -ge 0) { $src = $src.Substring(0, $globIndex).TrimEnd('/') }
        if ([string]::IsNullOrEmpty($src)) { return $true }
        if ([string]::Equals($Relative, $src, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($Relative.StartsWith($src + '/', [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($src.StartsWith($Relative + '/', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Update-CustomEditorButtons {
    if ($null -eq $script:CustomEditor) { return }
    $ui = $script:CustomEditor.Ui
    $hasSelection = ($null -ne $ui.AdditionsGrid.SelectedItem)
    $ui.EditButton.IsEnabled = $hasSelection
    $ui.DeleteButton.IsEnabled = $hasSelection
}

function Update-CustomEditorUi {
    if ($null -eq $script:CustomEditor) { return }
    $ui = $script:CustomEditor.Ui
    $rules = $script:CustomEditor.Rules.ToArray()
    $sourceRoot = ([string]$script:Ui.SourceBox.Text).Trim()
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($rule in $rules) {
        $sourceLabel = if ([string]::IsNullOrEmpty([string]$rule.Source)) { '.' } else { [string]$rule.Source }
        $destinationLabel = if ([string]::IsNullOrEmpty([string]$rule.Destination)) { '.' } else { [string]$rule.Destination }
        $pathLabel = if ([string]::Equals($sourceLabel, $destinationLabel, [StringComparison]::OrdinalIgnoreCase)) { $sourceLabel } else { "$sourceLabel → $destinationLabel" }
        $rows.Add([pscustomobject]@{
            PathLabel   = $pathLabel
            ModeLabel   = Get-CustomRuleModeLabel ([string]$rule.Mode)
            IsFolder    = Test-GtnhRuleSourceIsDirectory -SourceRoot $sourceRoot -Source ([string]$rule.Source)
            Rule        = $rule
        })
    }
    $ui.AdditionsGrid.ItemsSource = $rows.ToArray()
    $ui.CountText.Text = Get-GtnhText $(if ($script:CustomEditor.Kind -eq 'base') { "Правил: $($rules.Count)" } else { "Правил: $($rules.Count)" })
    if ($rules.Count -eq 0) {
        $ui.AdditionsGrid.Visibility = [Windows.Visibility]::Collapsed
        $ui.EmptyState.Visibility = [Windows.Visibility]::Visible
    } else {
        $ui.AdditionsGrid.Visibility = [Windows.Visibility]::Visible
        $ui.EmptyState.Visibility = [Windows.Visibility]::Collapsed
    }
    Update-CustomEditorButtons
}

function Reload-CustomProfileOwnRules {
    if ($null -eq $script:CustomEditor) { return }
    $newList = New-Object System.Collections.Generic.List[object]
    try {
        $profile = Read-GtnhProfile -Path $script:CustomEditor.ProfilePath
        $sourceRules = if ($script:CustomEditor.Kind -eq 'base') { @($profile.Rules) } else { @($profile.OwnRules) }
        foreach ($rule in $sourceRules) { $newList.Add($rule) }
    } catch {
        Show-CustomEditorMessage ("Не удалось перечитать профиль:`n" + $_.Exception.Message) 'Профиль' ([Windows.MessageBoxImage]::Error)
    }
    $script:CustomEditor.Rules = $newList
}

function Save-CustomProfileOwnRules {
    if ($null -eq $script:CustomEditor -or $script:CustomEditor.Kind -ne 'custom') { return $false }
    try {
        $payloadRules = New-Object System.Collections.Generic.List[object]
        foreach ($r in $script:CustomEditor.Rules.ToArray()) {
            $payloadRules.Add([ordered]@{
                id          = [string]$r.Id
                title       = [string]$r.Title
                source      = [string]$r.Source
                destination = [string]$r.Destination
                mode        = [string]$r.Mode
                include     = @($r.Include)
                exclude     = @($r.Exclude)
                required    = [bool]$r.Required
                enabled     = [bool]$r.Enabled
            })
        }
        $payload = [ordered]@{
            schemaVersion = 1
            name          = [string]$script:CustomEditor.ProfileName
            description   = [string]$script:CustomEditor.ProfileDescription
            extends       = 'wiki-default'
            rules         = @($payloadRules.ToArray())
        }
        $json = $payload | ConvertTo-Json -Depth 12
        [IO.File]::WriteAllText($script:CustomEditor.ProfilePath, $json, [Text.UTF8Encoding]::new($false))
        $profile = Read-GtnhProfile -Path $script:CustomEditor.ProfilePath
        $newList = New-Object System.Collections.Generic.List[object]
        foreach ($rule in @($profile.OwnRules)) { $newList.Add($rule) }
        $script:CustomEditor.Rules = $newList
        $script:CustomEditor.Changed = $true
        return $true
    } catch {
        Show-CustomEditorMessage ("Не удалось сохранить профиль:`n" + $_.Exception.Message) 'Профиль' ([Windows.MessageBoxImage]::Error)
        Reload-CustomProfileOwnRules
        Update-CustomEditorUi
        return $false
    }
}

function Save-CustomProfileBaseRules {
    if ($null -eq $script:CustomEditor -or $script:CustomEditor.Kind -ne 'base') { return $false }
    try {
        $result = Save-GtnhBaseProfile -Path $script:CustomEditor.ProfilePath -Rules $script:CustomEditor.Rules.ToArray() -BackupDirectory $script:CustomEditor.BackupDirectory
        $script:CustomEditor.LastBackupPath = [string]$result.BackupPath
        $newList = New-Object System.Collections.Generic.List[object]
        foreach ($rule in @($result.Profile.Rules)) { $newList.Add($rule) }
        $script:CustomEditor.Rules = $newList
        $script:CustomEditor.Changed = $true
        $script:CustomEditor.Dirty = $false
        return $true
    } catch {
        Show-CustomEditorMessage ("Не удалось сохранить базу:`n`n" + $_.Exception.Message) 'База wiki default' ([Windows.MessageBoxImage]::Error)
        return $false
    }
}

function Complete-CustomEditorChanges {
    if ($null -eq $script:CustomEditor) { return $false }
    if ($script:CustomEditor.Kind -eq 'base') {
        $script:CustomEditor.Dirty = $true
        $script:CustomEditor.Ui.BaseInfoText.Text = Get-GtnhText 'Есть несохранённые изменения.'
        Update-CustomEditorUi
        return $true
    }
    if (Save-CustomProfileOwnRules) {
        Update-CustomEditorUi
        return $true
    }
    return $false
}

function Update-CustomRuleEditorInfo {
    if ($null -eq $script:CustomRuleEditorState) { return }
    $state = $script:CustomRuleEditorState
    $ui = $state.Ui
    $kindLabel = 'источник не найден'
    $relative = ([string]$ui.SourceBox.Text).Trim()
    if (-not [string]::IsNullOrWhiteSpace($relative) -and $relative -notmatch '[\*\?]') {
        try {
            $normalized = ConvertTo-SafeGtnhRelativePath -Value $relative -Label 'Путь' -AllowEmpty
            $fullSource = Join-GtnhFullPath -Root ([string]$state.SourceRoot) -Relative $normalized
            $kind = Get-GtnhPathKind $fullSource
            if ($kind -eq 'Directory') { $kindLabel = 'папка' }
            elseif ($kind -eq 'File') { $kindLabel = 'файл' }
        } catch { }
    }
    if ([bool]$state.IsBase) {
        $ui.HeaderSubtitle.Text = Get-GtnhText "wiki default · $kindLabel"
    } else {
        $displayLabel = if ($kindLabel -eq 'папка') { 'Папка' } elseif ($kindLabel -eq 'файл') { 'Файл' } else { 'Источник не найден' }
        $ui.HeaderSubtitle.Text = Get-GtnhText $displayLabel
    }
}

function Save-CustomRuleEditorFromUi {
    if ($null -eq $script:CustomRuleEditorState) { return }
    $state = $script:CustomRuleEditorState
    $ui = $state.Ui
    try {
        $isBase = [bool]$state.IsBase
        $path = ConvertTo-SafeGtnhRelativePath -Value $ui.SourceBox.Text -Label 'Путь'
        if (-not $isBase -and (Test-CustomAdditionOverlapsBase $path)) {
            throw "«$path» уже входит в wiki default. Изменить базу можно кнопкой «Изменить базу…»."
        }
        foreach ($other in @($script:CustomEditor.Rules.ToArray())) {
            if ([string]::Equals([string]$other.Id, [string]$state.Rule.Id, [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ([string]::Equals([string]$other.Source, $path, [StringComparison]::OrdinalIgnoreCase) -or
                [string]::Equals([string]$other.Destination, $path, [StringComparison]::OrdinalIgnoreCase)) {
                throw "«$path» уже добавлено."
            }
        }
        $warning = Get-CustomFolderWarning $path
        if ($null -ne $warning -and -not [string]::Equals($path, [string]$state.Rule.Source, [StringComparison]::OrdinalIgnoreCase)) {
            if (-not (Confirm-CustomEditor -Text ($warning + "`n`nСохранить этот путь?") -Title 'Внимание')) { return }
        }
        $title = $path
        if ($isBase) {
            $oldTitle = [string]$state.Rule.Title
            if (-not [string]::IsNullOrWhiteSpace($oldTitle) -and -not [string]::Equals($oldTitle, [string]$state.Rule.Source, [StringComparison]::Ordinal)) {
                $title = $oldTitle
            }
        }
        $updated = [pscustomobject]@{
            Id          = [string]$state.Rule.Id
            Title       = $title
            Source      = $path
            Destination = $path
            Mode        = 'replace'
            Include     = @($state.Rule.Include)
            Exclude     = @($state.Rule.Exclude)
            Required    = $false
            Enabled     = $true
            Origin      = if ($isBase) { 'profile' } else { 'custom' }
        }
        $state.Dialog.Tag = $updated
        $state.Dialog.DialogResult = $true
    } catch {
        $ui.ErrorText.Text = Get-GtnhText ([string]$_.Exception.Message)
        $ui.ErrorText.Visibility = [Windows.Visibility]::Visible
    }
}

function Show-CustomRuleEditor {
    param(
        [Parameter(Mandatory = $true)]$Rule,
        [AllowEmptyString()][string]$SourceRoot = '',
        [switch]$IsNew
    )
    $isBase = ($null -ne $script:CustomEditor -and $script:CustomEditor.Kind -eq 'base')
    $dialog = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'CustomRuleDialog.xaml'), [Text.Encoding]::UTF8))
    $dialog.Owner = $script:CustomEditor.Window
    $dialog.Icon = $script:Window.Icon
    $dialog.Title = if ($isBase) { 'Правило базы' } else { 'Правило' }
    $names = @('HeaderTitle', 'HeaderSubtitle', 'TitleLabel', 'TitleBox', 'SourceLabel', 'SourceBox', 'AdditionHintPanel', 'DestinationPanel', 'DestinationBox', 'ModePanel', 'ModeCombo', 'ModeInfoText', 'AdvancedOptionsPanel', 'EnabledCheck', 'RequiredCheck', 'ErrorText', 'CancelButton', 'SaveButton')
    $ui = @{}
    foreach ($name in $names) {
        $control = $dialog.FindName($name)
        if ($null -eq $control) { throw "В XAML CustomRuleDialog не найден элемент $name." }
        $ui[$name] = $control
    }
    $ruleCopy = [pscustomobject]@{
        Id          = [string]$Rule.Id
        Title       = [string]$Rule.Title
        Source      = [string]$Rule.Source
        Destination = [string]$Rule.Destination
        Mode        = [string]$Rule.Mode
        Include     = @($Rule.Include)
        Exclude     = @($Rule.Exclude)
        Required    = [bool]$Rule.Required
        Enabled     = [bool]$Rule.Enabled
        Origin      = if ($isBase) { 'profile' } else { 'custom' }
    }
    $kind = 'Missing'
    if (-not [string]::IsNullOrWhiteSpace($SourceRoot) -and -not [string]::IsNullOrWhiteSpace([string]$ruleCopy.Source) -and [string]$ruleCopy.Source -notmatch '[\*\?]') {
        try {
            $fullSource = Join-GtnhFullPath -Root $SourceRoot -Relative ([string]$ruleCopy.Source)
            $kind = Get-GtnhPathKind $fullSource
        } catch { $kind = 'Missing' }
    }
    $isDirectory = ($kind -eq 'Directory')
    $kindLabel = if ($kind -eq 'Directory') { 'папка' } elseif ($kind -eq 'File') { 'файл' } else { 'источник не найден' }
    if ($isBase) {
        $ui.HeaderTitle.Text = if ($IsNew) { 'Новое правило базы' } else { 'Правило базы' }
        $ui.HeaderSubtitle.Text = if ([string]::IsNullOrWhiteSpace([string]$ruleCopy.Source)) { 'wiki default' } else { "wiki default · $kindLabel" }
    } else {
        $ui.HeaderTitle.Text = if ($IsNew) { 'Новое правило' } else { 'Изменить правило' }
        $ui.HeaderSubtitle.Text = if ($kind -eq 'Directory') { 'Папка' } elseif ($kind -eq 'File') { 'Файл' } else { 'Источник не найден' }
    }
    $ui.TitleLabel.Visibility = [Windows.Visibility]::Collapsed
    $ui.TitleBox.Visibility = [Windows.Visibility]::Collapsed
    $ui.SourceLabel.Text = 'Путь'
    $ui.SourceBox.IsReadOnly = $false
    $ui.SourceBox.IsTabStop = $true
    $ui.SourceBox.ToolTip = $null
    $ui.AdditionHintPanel.Visibility = [Windows.Visibility]::Visible
    $ui.DestinationPanel.Visibility = [Windows.Visibility]::Collapsed
    $ui.ModePanel.Visibility = [Windows.Visibility]::Collapsed
    $ui.AdvancedOptionsPanel.Visibility = [Windows.Visibility]::Collapsed
    $ui.SourceBox.Text = if ([string]::IsNullOrEmpty([string]$ruleCopy.Source)) { '.' } else { [string]$ruleCopy.Source }
    $ui.DestinationBox.Text = if ([string]::IsNullOrEmpty([string]$ruleCopy.Destination)) { '.' } else { [string]$ruleCopy.Destination }
    $modes = @(
        [pscustomobject]@{ Value = 'replace'; Label = 'Заменить одноимённые' },
        [pscustomobject]@{ Value = 'add'; Label = 'Только отсутствующие' }
    )
    $ui.ModeCombo.ItemsSource = $modes
    $ui.ModeCombo.SelectedIndex = if ($ruleCopy.Mode -eq 'add') { 1 } else { 0 }
    $ui.EnabledCheck.IsChecked = [bool]$ruleCopy.Enabled
    $ui.RequiredCheck.IsChecked = [bool]$ruleCopy.Required
    $script:CustomRuleEditorState = @{ Dialog = $dialog; Ui = $ui; Rule = $ruleCopy; IsDirectory = $isDirectory; SourceRoot = $SourceRoot; IsBase = $isBase }
    $ui.ModeCombo.Add_SelectionChanged({ Update-CustomRuleEditorInfo })
    $ui.SourceBox.Add_TextChanged({ Update-CustomRuleEditorInfo })
    $ui.SaveButton.Add_Click({ Save-CustomRuleEditorFromUi })
    Update-CustomRuleEditorInfo
    Translate-GtnhWpfTree $dialog
    try {
        [void]$dialog.ShowDialog()
        if ($dialog.DialogResult -eq $true) { return $dialog.Tag }
        return $null
    } finally {
        if ($null -ne $script:CustomRuleEditorState -and $script:CustomRuleEditorState.Dialog -eq $dialog) {
            $script:CustomRuleEditorState = $null
        }
    }
}

function Get-CustomFolderWarning {
    param([string]$Relative)
    $normalized = $Relative.ToLowerInvariant()
    if ($normalized -eq 'mods') {
        return 'В папке mods лежат старые версии штатных модов GTNH. Для дополнительных модов выбирайте отдельные .jar-файлы.'
    }
    if ($normalized -eq 'config') {
        return 'Wiki GTNH не рекомендует переносить папку config целиком.'
    }
    if ($normalized -eq 'serverutilities') {
        return 'serverutilities может перезаписать новые права, дома и загрузку чанков.'
    }
    return $null
}

function Add-CustomEditorFiles {
    if ($null -eq $script:CustomEditor) { return }
    $sourceRoot = Get-CustomSourceRoot
    if ($null -eq $sourceRoot) { return }
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Title = Get-GtnhText 'Файлы в старом инстансе'
    $dialog.Multiselect = $true
    $dialog.CheckFileExists = $true
    $dialog.RestoreDirectory = $true
    $initial = [string]$script:CustomEditor.LastFolder
    if ([string]::IsNullOrWhiteSpace($initial) -or -not [IO.Directory]::Exists($initial)) { $initial = $sourceRoot }
    $dialog.InitialDirectory = $initial
    if ($dialog.ShowDialog($script:CustomEditor.Window) -ne $true) { return }
    $selectedFiles = @($dialog.FileNames)
    if ($selectedFiles.Count -gt 0) { $script:CustomEditor.LastFolder = [IO.Path]::GetDirectoryName($selectedFiles[0]) }
    $newRules = New-Object System.Collections.Generic.List[object]
    $skipped = New-Object System.Collections.Generic.List[string]
    foreach ($file in $selectedFiles) {
        try {
            $rel = Get-CustomRelativePath -SourceRoot $sourceRoot -SelectedFull $file
            if ($rel -eq '.') { throw 'Это не файл.' }
        } catch {
            $skipped.Add($_.Exception.Message)
            continue
        }
        if ($script:CustomEditor.Kind -eq 'custom') {
            if (Test-CustomAdditionOverlapsBase $rel) {
                $skipped.Add("$rel — уже в wiki default")
                continue
            }
        }
        $existing = @($script:CustomEditor.Rules.ToArray() | Where-Object { [string]::Equals([string]$_.Source, $rel, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)
        if ($existing.Count -gt 0) {
            $skipped.Add("$rel — уже добавлено")
            continue
        }
        $usedIds = @($newRules | ForEach-Object { $_.Id })
        $rule = New-CustomUiRule -Id (New-CustomRuleId -AdditionalUsed $usedIds) -Title $rel -Source $rel -Destination $rel
        $newRules.Add($rule)
    }
    if ($newRules.Count -eq 0) {
        $detail = if ($skipped.Count -gt 0) { "`n`n" + ($skipped.ToArray() -join "`n") } else { '' }
        Show-CustomEditorMessage ("Файлы не добавлены.$detail") (Get-ProfileEditorTitle) ([Windows.MessageBoxImage]::Warning)
        return
    }
    if ($newRules.Count -eq 1) {
        $accepted = Show-CustomRuleEditor -Rule $newRules[0] -SourceRoot $sourceRoot -IsNew
        if ($null -eq $accepted) { return }
        $newRules[0] = $accepted
    }
    foreach ($rule in $newRules) { $script:CustomEditor.Rules.Add($rule) }
    if (Complete-CustomEditorChanges) {
        if ($skipped.Count -gt 0) {
            Show-CustomEditorMessage ("Часть файлов пропущена:`n`n" + ($skipped.ToArray() -join "`n")) (Get-ProfileEditorTitle) ([Windows.MessageBoxImage]::Information)
        }
    }
}

function Add-CustomEditorFolder {
    if ($null -eq $script:CustomEditor) { return }
    $sourceRoot = Get-CustomSourceRoot
    if ($null -eq $sourceRoot) { return }
    $initial = [string]$script:CustomEditor.LastFolder
    if ([string]::IsNullOrWhiteSpace($initial) -or -not [IO.Directory]::Exists($initial)) { $initial = $sourceRoot }
    $chosen = Select-UiFolder -Title 'Папка в старом инстансе' -Initial $initial -OwnerWindow $script:CustomEditor.Window
    if ([string]::IsNullOrWhiteSpace($chosen)) { return }
    try {
        $rel = Get-CustomRelativePath -SourceRoot $sourceRoot -SelectedFull $chosen
    } catch {
        Show-CustomEditorMessage $_.Exception.Message 'Папка вне инстанса' ([Windows.MessageBoxImage]::Warning)
        return
    }
    $script:CustomEditor.LastFolder = [IO.Path]::GetDirectoryName($chosen)
    if ($script:CustomEditor.Kind -eq 'custom') {
        if (Test-CustomAdditionOverlapsBase $rel) {
            Show-CustomEditorMessage "«$rel» уже входит в wiki default. Изменить базу можно кнопкой «Изменить базу…»." (Get-ProfileEditorTitle) ([Windows.MessageBoxImage]::Information)
            return
        }
    }
    $existing = @($script:CustomEditor.Rules.ToArray() | Where-Object { [string]::Equals([string]$_.Source, $rel, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)
    if ($existing.Count -gt 0) {
        Show-CustomEditorMessage "«$rel» уже добавлено." (Get-ProfileEditorTitle) ([Windows.MessageBoxImage]::Information)
        return
    }
    $warning = Get-CustomFolderWarning $rel
    if ($null -ne $warning) {
        if (-not (Confirm-CustomEditor -Text ($warning + "`n`nДобавить всю папку?") -Title 'Внимание')) { return }
    }
    $title = if ($rel -eq '.') { 'Весь инстанс' } else { $rel }
    $rule = New-CustomUiRule -Id (New-CustomRuleId) -Title $title -Source $rel -Destination $rel
    $accepted = Show-CustomRuleEditor -Rule $rule -SourceRoot $sourceRoot -IsNew
    if ($null -eq $accepted) { return }
    $script:CustomEditor.Rules.Add($accepted)
    [void](Complete-CustomEditorChanges)
}

function Edit-CustomEditorSelected {
    if ($null -eq $script:CustomEditor) { return }
    $selected = $script:CustomEditor.Ui.AdditionsGrid.SelectedItem
    if ($null -eq $selected) { return }
    if ($script:CustomEditor.Kind -eq 'base') {
        $sourceRoot = $script:Ui.SourceBox.Text.Trim()
    } else {
        $sourceRoot = Get-CustomSourceRoot
        if ($null -eq $sourceRoot) { return }
    }
    $original = $selected.Rule
    $updated = Show-CustomRuleEditor -Rule $original -SourceRoot $sourceRoot
    if ($null -eq $updated) { return }
    $rules = $script:CustomEditor.Rules
    for ($i = 0; $i -lt $rules.Count; $i++) {
        if ([string]::Equals([string]$rules[$i].Id, [string]$original.Id, [StringComparison]::OrdinalIgnoreCase)) {
            $rules[$i] = $updated
            break
        }
    }
    [void](Complete-CustomEditorChanges)
}

function Remove-CustomEditorSelected {
    if ($null -eq $script:CustomEditor) { return }
    $selected = $script:CustomEditor.Ui.AdditionsGrid.SelectedItem
    if ($null -eq $selected) { return }
    $rule = $selected.Rule
    $what = 'правило'
    if (-not (Confirm-CustomEditor -Text "Удалить $what «$($rule.Source)»?" -Title (Get-ProfileEditorTitle))) { return }
    $rules = $script:CustomEditor.Rules
    for ($i = 0; $i -lt $rules.Count; $i++) {
        if ([string]::Equals([string]$rules[$i].Id, [string]$rule.Id, [StringComparison]::OrdinalIgnoreCase)) {
            $rules.RemoveAt($i)
            break
        }
    }
    [void](Complete-CustomEditorChanges)
}

function Reset-CustomEditorBaseRules {
    if ($null -eq $script:CustomEditor -or $script:CustomEditor.Kind -ne 'base') { return }
    $stockPath = [string]$script:CustomEditor.StockPath
    if (-not [IO.File]::Exists((ConvertTo-GtnhExtendedPath $stockPath))) {
        Show-CustomEditorMessage "Не найден эталонный профиль:`n$stockPath" 'База wiki default' ([Windows.MessageBoxImage]::Error)
        return
    }
    try {
        $stock = Read-GtnhProfile -Path $stockPath
    } catch {
        Show-CustomEditorMessage ("Не удалось прочитать эталон:`n`n" + $_.Exception.Message) 'База wiki default' ([Windows.MessageBoxImage]::Error)
        return
    }
    if (-not (Confirm-CustomEditor -Text "Загрузить эталонные правила wiki default?`n`nНесохранённые изменения в этом окне будут заменены. Сохранённая база изменится только после нажатия «Сохранить»." -Title 'Сбросить к стандарту')) { return }
    $newList = New-Object System.Collections.Generic.List[object]
    foreach ($rule in @($stock.Rules | Where-Object { $_.Enabled })) {
        $newList.Add((ConvertTo-CustomAdditionRule -Rule $rule -PreserveTitle))
    }
    $script:CustomEditor.Rules = $newList
    $script:CustomEditor.Dirty = $true
    Update-CustomEditorUi
    $script:CustomEditor.Ui.BaseInfoText.Text = Get-GtnhText 'Загружен эталон. Нажмите «Сохранить».'
}

function Close-CustomProfileEditor {
    if ($null -eq $script:CustomEditor) { return }
    $state = $script:CustomEditor
    if ($state.Kind -eq 'base' -and [bool]$state.Dirty) {
        if (-not (Confirm-CustomEditor -Text "Закрыть без сохранения?`n`nНесохранённые изменения базы будут потеряны." -Title 'Закрыть редактор базы')) { return }
        $state.Dirty = $false
    }
    $state.AllowClose = $true
    $state.Window.Close()
}

function Save-AndClose-CustomProfileEditor {
    if ($null -eq $script:CustomEditor) { return }
    $state = $script:CustomEditor
    if ($state.Kind -eq 'base') {
        if ([bool]$state.Dirty) {
            if (-not (Save-CustomProfileBaseRules)) { return }
            $backupName = [IO.Path]::GetFileName([string]$state.LastBackupPath)
            $message = "База wiki default сохранена.`n`nИзменения уже действуют во всех профилях.`nРезервная копия: profiles\.backups\$backupName"
            Show-CustomEditorMessage $message 'База wiki default' ([Windows.MessageBoxImage]::Information)
        }
    }
    $state.AllowClose = $true
    $state.Window.Close()
}

function Show-ProfileRulesEditor {
    param(
        [Parameter(Mandatory = $true)]$ProfileItem,
        [ValidateSet('custom', 'base')][string]$Kind = 'custom'
    )
    if ($null -ne $script:CustomEditor) { return $false }
    $isBase = ($Kind -eq 'base')
    if ($null -eq $ProfileItem -or -not [bool]$ProfileItem.Valid) { return $false }
    if ($isBase -and -not [bool]$ProfileItem.IsBase) { return $false }
    if (-not $isBase -and -not [bool]$ProfileItem.IsDerived) { return $false }
    try {
        $profile = Read-GtnhProfile -Path ([string]$ProfileItem.Path)
    } catch {
        Show-UiMessage ("Не удалось открыть профиль:`n`n" + $_.Exception.Message) 'Профиль' ([Windows.MessageBoxImage]::Error)
        return $false
    }
    $window = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'CustomAdditionsWindow.xaml'), [Text.Encoding]::UTF8))
    $window.Owner = $script:Window
    $window.Icon = $script:Window.Icon
    $window.Title = if ($isBase) { 'Редактор базы wiki default — GTNH Migrator' } else { "Уникальные правила — $($profile.Name)" }
    $names = @('TitleText', 'HeaderSubtitle', 'AddFileButton', 'AddFolderButton', 'EditButton', 'DeleteButton', 'CountText', 'AdditionsGrid', 'EmptyState', 'EmptyTitleText', 'EmptySubtitleText', 'BaseInfoText', 'ResetButton', 'CancelButton', 'DoneButton')
    $ui = @{}
    foreach ($name in $names) {
        $control = $window.FindName($name)
        if ($null -eq $control) { throw "В XAML CustomAdditionsWindow не найден элемент $name." }
        $ui[$name] = $control
    }
    $rules = New-Object System.Collections.Generic.List[object]
    $normalizedLegacy = $false
    $ui.AdditionsGrid.Columns[1].Visibility = [Windows.Visibility]::Collapsed
    if ($isBase) {
        $ui.TitleText.Text = 'Редактор базы'
        $ui.HeaderSubtitle.Text = 'wiki default · изменения затрагивают все профили'
        $ui.ResetButton.Visibility = [Windows.Visibility]::Visible
        $ui.CancelButton.Visibility = [Windows.Visibility]::Visible
        $ui.DoneButton.Content = 'Сохранить'
        $ui.BaseInfoText.Text = 'Перед сохранением создаётся резервная копия.'
        $ui.EmptyTitleText.Text = 'Правил нет'
        $ui.EmptySubtitleText.Text = 'Нажмите «Файл» или «Папка».'
        if (@($profile.Rules | Where-Object { -not $_.Enabled }).Count -gt 0) { $normalizedLegacy = $true }
        foreach ($rule in @($profile.Rules | Where-Object { $_.Enabled })) {
            $canonical = ConvertTo-CustomAdditionRule -Rule $rule -PreserveTitle
            if ([string]$rule.Title -cne [string]$canonical.Title -or
                [string]$rule.Source -cne [string]$canonical.Source -or
                [string]$rule.Destination -cne [string]$canonical.Destination -or
                [string]$rule.Mode -ne [string]$canonical.Mode -or
                [bool]$rule.Required -ne [bool]$canonical.Required -or
                [bool]$rule.Enabled -ne [bool]$canonical.Enabled) {
                $normalizedLegacy = $true
            }
            $rules.Add($canonical)
        }
    } else {
        $ui.TitleText.Text = 'Уникальные правила'
        $ui.HeaderSubtitle.Text = "Профиль «$($profile.Name)»"
        $ui.ResetButton.Visibility = [Windows.Visibility]::Collapsed
        $ui.CancelButton.Visibility = [Windows.Visibility]::Collapsed
        $ui.DoneButton.Content = 'Готово'
        $ui.BaseInfoText.Text = "База: wiki default · $($profile.BaseRuleCount) правил · здесь не изменяется"
        foreach ($rule in @($profile.OwnRules)) {
            $canonical = ConvertTo-CustomAdditionRule -Rule $rule
            if ([string]$rule.Title -cne [string]$canonical.Title -or
                [string]$rule.Source -cne [string]$canonical.Source -or
                [string]$rule.Destination -cne [string]$canonical.Destination -or
                [string]$rule.Mode -ne [string]$canonical.Mode -or
                [bool]$rule.Required -ne [bool]$canonical.Required -or
                [bool]$rule.Enabled -ne [bool]$canonical.Enabled) {
                $normalizedLegacy = $true
            }
            $rules.Add($canonical)
        }
    }
    $script:CustomEditor = @{
        Window      = $window
        Ui          = $ui
        Kind        = $Kind
        ProfilePath = [string]$profile.SourcePath
        ProfileName = [string]$profile.Name
        ProfileDescription = [string]$profile.Description
        BaseRules   = if ($isBase) { @() } else { @($profile.Rules | Where-Object { $_.Origin -eq 'base' -and $_.Enabled }) }
        Rules       = $rules
        Changed     = $false
        Dirty       = $false
        AllowClose  = $false
        LastBackupPath = $null
        BackupDirectory = Join-Path $script:ProfilesDir '.backups'
        StockPath   = Join-Path $script:ProfilesDir 'defaults\wiki-default.profile.json'
        LastFolder  = $script:Ui.SourceBox.Text.Trim()
    }
    $ui.AdditionsGrid.Add_SelectionChanged({ Update-CustomEditorButtons })
    $ui.AdditionsGrid.Add_MouseDoubleClick({ param($sender, $eventArgs); Edit-CustomEditorSelected })
    $ui.AddFileButton.Add_Click({ Add-CustomEditorFiles })
    $ui.AddFolderButton.Add_Click({ Add-CustomEditorFolder })
    $ui.EditButton.Add_Click({ Edit-CustomEditorSelected })
    $ui.DeleteButton.Add_Click({ Remove-CustomEditorSelected })
    $ui.ResetButton.Add_Click({ Reset-CustomEditorBaseRules })
    $ui.CancelButton.Add_Click({ Close-CustomProfileEditor })
    $ui.DoneButton.Add_Click({ Save-AndClose-CustomProfileEditor })
    $window.Add_Closing({
        param($sender, $eventArgs)
        $state = $script:CustomEditor
        if ($null -eq $state -or $state.Kind -ne 'base' -or [bool]$state.AllowClose) { return }
        if ([bool]$state.Dirty) {
            if (-not (Confirm-CustomEditor -Text "Закрыть без сохранения?`n`nНесохранённые изменения базы будут потеряны." -Title 'Закрыть редактор базы')) {
                $eventArgs.Cancel = $true
            }
        }
    })
    $window.Add_PreviewKeyDown({
        param($sender, $eventArgs)
        if ($null -ne $script:CustomEditor -and $script:CustomEditor.Kind -eq 'base' -and $eventArgs.Key -eq [Windows.Input.Key]::Escape) {
            $eventArgs.Handled = $true
            Close-CustomProfileEditor
        }
    })
    if ($normalizedLegacy) {
        if ($isBase) {
            $script:CustomEditor.Dirty = $true
            $ui.BaseInfoText.Text = Get-GtnhText 'Есть несохранённые изменения.'
        } else {
            [void](Save-CustomProfileOwnRules)
        }
    }
    Update-CustomEditorUi
    Translate-GtnhWpfTree $window
    $changed = $false
    try {
        [void]$window.ShowDialog()
        $changed = [bool]$script:CustomEditor.Changed
    } finally {
        $script:CustomEditor = $null
    }
    return $changed
}

function Show-CustomAdditionsManager {
    param([Parameter(Mandatory = $true)]$ProfileItem)
    return Show-ProfileRulesEditor -ProfileItem $ProfileItem -Kind custom
}

function Show-BaseProfileEditor {
    param([Parameter(Mandatory = $true)]$ProfileItem)
    return Show-ProfileRulesEditor -ProfileItem $ProfileItem -Kind base
}

function Show-NewProfileNameDialog {
    param([string]$DefaultName = 'Мой GTNH')
    $dialog = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ProfileNameDialog.xaml'), [Text.Encoding]::UTF8))
    $dialog.Owner = $script:Window
    $dialog.Icon = $script:Window.Icon
    $ui = @{}
    foreach ($name in @('NameBox', 'ErrorText', 'CancelButton', 'CreateButton')) {
        $control = $dialog.FindName($name)
        if ($null -eq $control) { throw "В XAML ProfileNameDialog не найден элемент $name." }
        $ui[$name] = $control
    }
    $ui.NameBox.Text = $DefaultName
    $script:ProfileNameDialogState = @{ Dialog = $dialog; Ui = $ui }
    $ui.CreateButton.Add_Click({
        if ($null -eq $script:ProfileNameDialogState) { return }
        $state = $script:ProfileNameDialogState
        $name = $state.Ui.NameBox.Text.Trim()
        $problem = $null
        if ([string]::IsNullOrWhiteSpace($name)) { $problem = 'Введите название.' }
        elseif ($name.Length -gt 80) { $problem = 'Не более 80 символов.' }
        else {
            $taken = @($script:State.Profiles | Where-Object { $_.Valid -and [string]::Equals([string]$_.DisplayName, $name, [StringComparison]::OrdinalIgnoreCase) })
            if ($taken.Count -gt 0) { $problem = 'Такое название уже есть.' }
        }
        if ($null -ne $problem) {
            $state.Ui.ErrorText.Text = Get-GtnhText $problem
            $state.Ui.ErrorText.Visibility = [Windows.Visibility]::Visible
            return
        }
        $state.Dialog.Tag = $name
        $state.Dialog.DialogResult = $true
    })
    $ui.NameBox.Add_TextChanged({
        if ($null -eq $script:ProfileNameDialogState) { return }
        $script:ProfileNameDialogState.Ui.ErrorText.Visibility = [Windows.Visibility]::Collapsed
    })
    Translate-GtnhWpfTree $dialog
    try {
        [void]$ui.NameBox.Focus()
        [void]$ui.NameBox.SelectAll()
        [void]$dialog.ShowDialog()
        if ($dialog.DialogResult -eq $true) { return [string]$dialog.Tag }
        return $null
    } finally {
        $script:ProfileNameDialogState = $null
    }
}

function Get-FreeCustomProfileName {
    $names = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in @($script:State.Profiles)) { if ($item.Valid) { [void]$names.Add([string]$item.DisplayName) } }
    $candidate = Get-GtnhText 'Мой GTNH'
    $number = 2
    while ($names.Contains($candidate)) {
        $candidate = Get-GtnhText "Мой GTNH $number"
        $number++
    }
    return $candidate
}

function New-CustomProfileFile {
    param([Parameter(Mandatory = $true)][string]$Name)
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $suffix = ''
    $number = 2
    do {
        $filePath = Join-Path $script:ProfilesDir ("my-$stamp$suffix.profile.json")
        $suffix = "-$number"
        $number++
    } while ([IO.File]::Exists($filePath))
    $payload = [ordered]@{
        schemaVersion = 1
        name          = $Name
        description   = Get-GtnhText 'wiki default + уникальные правила'
        extends       = 'wiki-default'
        rules         = @()
    }
    [IO.File]::WriteAllText($filePath, ($payload | ConvertTo-Json -Depth 12), [Text.UTF8Encoding]::new($false))
    $null = Read-GtnhProfile -Path $filePath
    return $filePath
}

function Invoke-ProfileAction {
    if ($script:State.Busy) { return $false }
    $item = $script:Ui.ProfileCombo.SelectedItem
    if ($null -eq $item -or -not [bool]$item.Valid) {
        Show-UiMessage 'Выберите корректный профиль.' 'Профиль' ([Windows.MessageBoxImage]::Information)
        return $false
    }
    if ([bool]$item.IsBase) {
        $name = Show-NewProfileNameDialog -DefaultName (Get-FreeCustomProfileName)
        if ([string]::IsNullOrWhiteSpace($name)) { return $false }
        $newPath = $null
        try { $newPath = New-CustomProfileFile -Name $name } catch {
            Show-UiMessage ("Не удалось создать профиль:`n`n" + $_.Exception.Message) 'Профиль' ([Windows.MessageBoxImage]::Error)
            return $false
        }
        Update-ProfileList -SelectPath $newPath
        $newItem = $script:Ui.ProfileCombo.SelectedItem
        $null = Show-CustomAdditionsManager -ProfileItem $newItem
        Update-ProfileList -SelectPath $newPath
        return $true
    }
    $changed = Show-CustomAdditionsManager -ProfileItem $item
    if ($changed) { Update-ProfileList -SelectPath ([string]$item.Path) }
    return $changed
}
