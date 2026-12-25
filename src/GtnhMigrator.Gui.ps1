[CmdletBinding()]
param(
    [string]$SourceRoot,
    [string]$TargetRoot,
    [string]$ProfilePath,
    [string]$BackupRoot,
    [string]$Language
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$script:AppRoot = Split-Path -Parent $PSScriptRoot
$script:ModulePath = Join-Path $PSScriptRoot 'GtnhMigrator.Core.psm1'
$script:ProfilesDir = Join-Path $script:AppRoot 'profiles'
$script:Window = $null
$script:Ui = @{}
$script:UiSettings = @{ lastProfileFile = ''; sourceRoot = ''; targetRoot = '' }
$script:State = @{}
$script:Palette = @{}
$script:BrushCache = @{}
$script:InitialSource = $SourceRoot
$script:InitialTarget = $TargetRoot
$script:InitialProfile = $ProfilePath
$script:CustomEditor = $null
$script:CustomRuleEditorState = $null
$script:ProfileNameDialogState = $null
$script:UiLanguageRestart = $false

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Import-Module $script:ModulePath -Force

if ([string]::IsNullOrWhiteSpace($BackupRoot)) {
    $script:BackupRoot = Get-GtnhDefaultBackupRoot -AppRoot $script:AppRoot
} else {
    $script:BackupRoot = ConvertTo-GtnhFullPath $BackupRoot
}

. (Join-Path $PSScriptRoot 'GtnhMigrator.CustomUi.ps1')

function Get-UiBrush {
    param([Parameter(Mandatory = $true)][string]$Color)
    if (-not $script:BrushCache.ContainsKey($Color)) {
        $brush = [Windows.Media.SolidColorBrush]::new([Windows.Media.ColorConverter]::ConvertFromString($Color))
        $brush.Freeze()
        $script:BrushCache[$Color] = $brush
    }
    return $script:BrushCache[$Color]
}

function Get-UiFlagImage {
    param([Parameter(Mandatory = $true)][string]$FileName)
    $path = Join-Path $PSScriptRoot "assets\$FileName"
    $bitmap = New-Object Windows.Media.Imaging.BitmapImage
    $bitmap.BeginInit()
    $bitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $bitmap.UriSource = [Uri]::new($path)
    $bitmap.EndInit()
    $bitmap.Freeze()
    $image = New-Object Windows.Controls.Image
    $image.Source = $bitmap
    $image.Width = 32
    $image.Height = 21
    $image.Stretch = [Windows.Media.Stretch]::Uniform
    return $image
}

function Update-UiLanguageButtons {
    $isRu = (Get-GtnhLanguage) -eq 'ru_RU'
    $activeBg = Get-UiBrush '#2F3944'
    $idleBg = Get-UiBrush '#181A1D'
    $activeBorder = Get-UiBrush '#B4C4D2'
    $idleBorder = Get-UiBrush '#3C4853'
    $script:Ui.LanguageRuButton.Background = if ($isRu) { $activeBg } else { $idleBg }
    $script:Ui.LanguageRuButton.BorderBrush = if ($isRu) { $activeBorder } else { $idleBorder }
    $script:Ui.LanguageRuButton.BorderThickness = [Windows.Thickness]::new($(if ($isRu) { 2 } else { 1 }))
    $script:Ui.LanguageRuButton.Opacity = if ($isRu) { 1.0 } else { 0.58 }
    $script:Ui.LanguageRuButton.ToolTip = 'Русский'
    $script:Ui.LanguageEnButton.Background = if ($isRu) { $idleBg } else { $activeBg }
    $script:Ui.LanguageEnButton.BorderBrush = if ($isRu) { $idleBorder } else { $activeBorder }
    $script:Ui.LanguageEnButton.BorderThickness = [Windows.Thickness]::new($(if ($isRu) { 1 } else { 2 }))
    $script:Ui.LanguageEnButton.Opacity = if ($isRu) { 0.58 } else { 1.0 }
    $script:Ui.LanguageEnButton.ToolTip = 'English'
}

function Initialize-UiPalette {
    $script:Palette = @{
        add = @{ Bg = (Get-UiBrush '#202E3A'); Fg = (Get-UiBrush '#B5D3E8') }
        replace = @{ Bg = (Get-UiBrush '#332C1E'); Fg = (Get-UiBrush '#EAC37C') }
        skip = @{ Bg = (Get-UiBrush '#24282C'); Fg = (Get-UiBrush '#B7C0C9') }
        unchanged = @{ Bg = (Get-UiBrush '#1D2D3E'); Fg = (Get-UiBrush '#8BC7EF') }
        issueError = @{ Bg = (Get-UiBrush '#371F1D'); Fg = (Get-UiBrush '#F09D95') }
        issueWarning = @{ Bg = (Get-UiBrush '#332C1E'); Fg = (Get-UiBrush '#EAC37C') }
        statusInfo = Get-UiBrush '#B3BBC4'
        statusSuccess = Get-UiBrush '#B5D3E8'
        statusError = Get-UiBrush '#F09D95'
        statusWarning = Get-UiBrush '#EAC37C'
        statusBusy = Get-UiBrush '#A6C3D8'
        statusMuted = Get-UiBrush '#7E8A95'
    }
}

function Write-UiLog {
    param([string]$Message)
    $line = "[{0}] {1}`n" -f ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')), $Message
    try {
        $logDir = Join-Path $env:LOCALAPPDATA 'GTNH-Migrator\logs'
        [void][IO.Directory]::CreateDirectory($logDir)
        $logPath = Join-Path $logDir 'ui.log'
        [IO.File]::AppendAllText($logPath, $line, [Text.UTF8Encoding]::new($false))
        return
    } catch { }
    try {
        $fallbackDir = Join-Path $script:AppRoot 'logs'
        [void][IO.Directory]::CreateDirectory($fallbackDir)
        [IO.File]::AppendAllText((Join-Path $fallbackDir 'ui.log'), $line, [Text.UTF8Encoding]::new($false))
    } catch { }
}

function Get-UiSettingsPath {
    return (Join-GtnhFullPath -Root $script:ProfilesDir -Relative '.state\ui.json')
}

function Read-UiSettings {
    $settings = @{ lastProfileFile = ''; sourceRoot = ''; targetRoot = '' }
    $path = Get-UiSettingsPath
    try {
        if (-not [IO.File]::Exists((ConvertTo-GtnhExtendedPath $path))) { return $settings }
        $saved = ([IO.File]::ReadAllText((ConvertTo-GtnhExtendedPath $path), [Text.Encoding]::UTF8) | ConvertFrom-Json)
        if ($null -eq $saved) { return $settings }
        $fileProperty = $saved.PSObject.Properties['lastProfileFile']
        if ($null -ne $fileProperty -and $null -ne $fileProperty.Value) {
            $file = [string]$fileProperty.Value
            if (-not [string]::IsNullOrWhiteSpace($file) -and [string]::Equals([IO.Path]::GetFileName($file), $file, [StringComparison]::OrdinalIgnoreCase)) {
                $settings.lastProfileFile = $file
            }
        }
        foreach ($name in @('sourceRoot', 'targetRoot')) {
            $property = $saved.PSObject.Properties[$name]
            if ($null -ne $property -and $null -ne $property.Value) { $settings[$name] = [string]$property.Value }
        }
    } catch {
        Write-UiLog "Не удалось прочитать сохранённые параметры: $($_.Exception.Message)"
    }
    return $settings
}

function Save-UiSettings {
    try {
        $path = Get-UiSettingsPath
        $directory = [IO.Path]::GetDirectoryName($path)
        [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $directory))
        $payload = [ordered]@{
            lastProfileFile = [string]$script:UiSettings.lastProfileFile
            sourceRoot      = [string]$script:UiSettings.sourceRoot
            targetRoot      = [string]$script:UiSettings.targetRoot
        }
        [IO.File]::WriteAllText((ConvertTo-GtnhExtendedPath $path), ($payload | ConvertTo-Json -Depth 3), [Text.UTF8Encoding]::new($false))
    } catch {
        Write-UiLog "Не удалось сохранить параметры интерфейса: $($_.Exception.Message)"
    }
}

function Save-UiSelectedProfile {
    param([AllowEmptyString()][string]$FileName)
    if ([string]::IsNullOrWhiteSpace($FileName)) { return }
    if ([string]$script:UiSettings.lastProfileFile -eq $FileName) { return }
    $script:UiSettings.lastProfileFile = $FileName
    Save-UiSettings
}

function Save-UiPaths {
    $source = ([string]$script:Ui.SourceBox.Text).Trim()
    $target = ([string]$script:Ui.TargetBox.Text).Trim()
    if ([string]$script:UiSettings.sourceRoot -eq $source -and [string]$script:UiSettings.targetRoot -eq $target) { return }
    $script:UiSettings.sourceRoot = $source
    $script:UiSettings.targetRoot = $target
    Save-UiSettings
}

function Get-UiSavedProfileFile {
    $file = [string]$script:UiSettings.lastProfileFile
    if ([string]::IsNullOrWhiteSpace($file)) { return '' }
    if (-not [string]::Equals([IO.Path]::GetFileName($file), $file, [StringComparison]::OrdinalIgnoreCase)) {
        return ''
    }
    return $file
}

function Get-UiSavedLanguage {
    try {
        $path = Join-GtnhFullPath -Root $script:ProfilesDir -Relative '.state\language.txt'
        if (-not [IO.File]::Exists((ConvertTo-GtnhExtendedPath $path))) { return '' }
        return (ConvertTo-GtnhLanguageCode ([IO.File]::ReadAllText((ConvertTo-GtnhExtendedPath $path), [Text.Encoding]::UTF8).Trim()))
    } catch {
        return ''
    }
}

function Save-UiLanguage {
    param([Parameter(Mandatory = $true)][string]$Code)
    try {
        $directory = Join-GtnhFullPath -Root $script:ProfilesDir -Relative '.state'
        [void][IO.Directory]::CreateDirectory((ConvertTo-GtnhExtendedPath $directory))
        $path = Join-GtnhFullPath -Root $script:ProfilesDir -Relative '.state\language.txt'
        [IO.File]::WriteAllText((ConvertTo-GtnhExtendedPath $path), $Code, [Text.UTF8Encoding]::new($false))
    } catch {
        Write-UiLog "Could not save interface language: $($_.Exception.Message)"
    }
}

function Translate-GtnhWpfTree {
    param([Parameter(Mandatory = $true)]$Root)
    $stack = New-Object System.Collections.Stack
    $stack.Push($Root)
    while ($stack.Count -gt 0) {
        $item = $stack.Pop()
        if ($null -eq $item) { continue }
        if ($item -is [Windows.Window]) { $item.Title = Get-GtnhText ([string]$item.Title) }
        if ($item -is [Windows.Controls.TextBlock]) { $item.Text = Get-GtnhText ([string]$item.Text) }
        if ($item -is [Windows.Controls.ContentControl] -and $item.Content -is [string]) {
            $item.Content = Get-GtnhText ([string]$item.Content)
        }
        if ($item -is [Windows.Controls.HeaderedContentControl] -and $item.Header -is [string]) {
            $item.Header = Get-GtnhText ([string]$item.Header)
        }
        if ($item -is [Windows.FrameworkElement] -and $item.ToolTip -is [string]) {
            $item.ToolTip = Get-GtnhText ([string]$item.ToolTip)
        }
        if ($item -is [Windows.Controls.DataGrid]) {
            foreach ($column in $item.Columns) {
                if ($column.Header -is [string]) { $column.Header = Get-GtnhText ([string]$column.Header) }
            }
        }
        foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($item)) {
            if ($child -is [Windows.DependencyObject]) { $stack.Push($child) }
        }
        if ($item -is [Windows.Controls.ContentControl] -and $item.Content -is [Windows.DependencyObject]) {
            $stack.Push($item.Content)
        }
    }
}

function Show-UiMessage {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [string]$Title = 'GTNH Migrator',
        [Windows.MessageBoxImage]$Image = [Windows.MessageBoxImage]::Information
    )
    [void][Windows.MessageBox]::Show($script:Window, (Get-GtnhText $Text), (Get-GtnhText $Title), [Windows.MessageBoxButton]::OK, $Image)
}

function Show-UiConfirm {
    param([Parameter(Mandatory = $true)][string]$Text, [string]$Title = 'Подтверждение')
    $answer = [Windows.MessageBox]::Show($script:Window, (Get-GtnhText $Text), (Get-GtnhText $Title), [Windows.MessageBoxButton]::YesNo, [Windows.MessageBoxImage]::Question, [Windows.MessageBoxResult]::No)
    return ($answer -eq [Windows.MessageBoxResult]::Yes)
}

function Format-UiLocalTime {
    param([AllowNull()][string]$Iso)
    if ([string]::IsNullOrWhiteSpace($Iso)) { return '—' }
    try {
        $dt = [DateTime]::Parse($Iso, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
        return $dt.ToLocalTime().ToString('dd.MM.yyyy HH:mm')
    } catch { return $Iso }
}

function Get-UiRuleDetailsToolTip {
    param([Parameter(Mandatory = $true)]$Result)
    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add("Файлов в сравнении: $([int]$Result.FileCount)")
    if ([int]$Result.CountAdd -gt 0) { $parts.Add("новых: $([int]$Result.CountAdd)") }
    if ([int]$Result.CountReplace -gt 0) { $parts.Add("заменить: $([int]$Result.CountReplace)") }
    if ([int]$Result.CountUnchanged -gt 0) { $parts.Add("без изменений: $([int]$Result.CountUnchanged)") }
    if ([int]$Result.CountSkip -gt 0) { $parts.Add("уже есть: $([int]$Result.CountSkip)") }
    if ([int]$Result.WarningCount -gt 0) { $parts.Add("предупреждений: $([int]$Result.WarningCount)") }
    if ([int]$Result.ErrorCount -gt 0) { $parts.Add("ошибок: $([int]$Result.ErrorCount)") }
    return (Get-GtnhText ($parts.ToArray() -join "`n"))
}

function Initialize-MainWindow {
    $xamlPath = Join-Path $PSScriptRoot 'MainWindow.xaml'
    $xamlText = [IO.File]::ReadAllText($xamlPath, [Text.Encoding]::UTF8)
    $window = [Windows.Markup.XamlReader]::Parse($xamlText)
    if ($window -isnot [Windows.Window]) { throw 'Не удалось загрузить главное окно из XAML.' }
    $names = @(
        'SourceBox', 'BrowseSource', 'TargetBox', 'BrowseTarget', 'ProfileCombo',
        'ProfileActionButton', 'EditBaseButton', 'OpenRulesFolderButton', 'ReloadProfilesButton', 'ProfileSummary', 'LanguageRuButton', 'LanguageEnButton', 'BrandIcon',
        'PlanHint',
        'PreviewButton', 'ExecuteButton', 'StatsPanel', 'StatAdd', 'StatReplace',
        'StatSkip', 'StatUnchanged', 'StatErrors', 'EmptyState', 'EmptyTitle',
        'EmptySubtitle', 'PlanTabs', 'FilesTab', 'PlanGrid', 'FilesEmptyText',
        'IssuesTab', 'IssuesGrid', 'IssuesEmptyText', 'PlanFooterText', 'BusyBar',
        'StatusBarBorder', 'StatusText', 'RollbackButton', 'CancelScanButton'
    )
    foreach ($name in $names) {
        $control = $window.FindName($name)
        if ($null -eq $control) { throw "В XAML не найден элемент управления $name." }
        $script:Ui[$name] = $control
    }
    $iconPath = Join-Path $PSScriptRoot 'assets\app.ico'
    if ([IO.File]::Exists($iconPath)) {
        try {
            $stream = [IO.File]::OpenRead($iconPath)
            try {
                $decoder = [Windows.Media.Imaging.IconBitmapDecoder]::new(
                    $stream,
                    [Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
                    [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                )
                $iconFrame = $decoder.Frames[0]
                foreach ($frame in $decoder.Frames) {
                    if ($frame.PixelWidth -gt $iconFrame.PixelWidth) { $iconFrame = $frame }
                }
                $window.Icon = $iconFrame
            } finally { $stream.Dispose() }
        } catch { Write-UiLog "Не удалось установить значок окна: $($_.Exception.Message)" }
    }
    $ui.LanguageRuButton.Content = Get-UiFlagImage 'flag_ru.png'
    $ui.LanguageEnButton.Content = Get-UiFlagImage 'flag_us.png'
    $brandPath = Join-Path $PSScriptRoot 'assets\app-icon.png'
    $brandBitmap = New-Object Windows.Media.Imaging.BitmapImage
    $brandBitmap.BeginInit()
    $brandBitmap.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $brandBitmap.UriSource = [Uri]::new($brandPath)
    $brandBitmap.EndInit()
    $brandBitmap.Freeze()
    $ui.BrandIcon.Source = $brandBitmap
    Translate-GtnhWpfTree $window
    return $window
}

function Set-UiStatus {
    param([string]$Text, [ValidateSet('Info', 'Success', 'Error', 'Warning', 'Busy')][string]$Kind = 'Info')
    $Text = Get-GtnhText $Text
    $script:Ui.StatusText.Text = $Text
    $script:Ui.StatusText.Visibility = if ([string]::IsNullOrWhiteSpace($Text)) { [Windows.Visibility]::Collapsed } else { [Windows.Visibility]::Visible }
    $script:Ui.StatusText.Foreground = $script:Palette["status$Kind"]
    $script:Ui.StatusText.ToolTip = $Text
    Update-UiBottomBarVisibility
}

function Update-UiBottomBarVisibility {
    if ($null -eq $script:Ui -or -not $script:Ui.ContainsKey('StatusBarBorder')) { return }
    $hasStatus = -not [string]::IsNullOrWhiteSpace([string]$script:Ui.StatusText.Text)
    $show = $hasStatus -or ($script:Ui.RollbackButton.Visibility -eq [Windows.Visibility]::Visible) -or ($script:Ui.BusyBar.Visibility -eq [Windows.Visibility]::Visible)
    $script:Ui.StatusBarBorder.Visibility = if ($show) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
}

function Reset-PlanView {
    param(
        [AllowEmptyString()][string]$Hint = '',
        [string]$Title = 'Здесь появится план',
        [string]$Subtitle = 'Выберите инстансы и профиль, затем нажмите «Проверить».'
    )
    $script:State.Plan = $null
    $script:Ui.PlanTabs.Visibility = [Windows.Visibility]::Collapsed
    $script:Ui.EmptyState.Visibility = [Windows.Visibility]::Visible
    $script:Ui.EmptyTitle.Text = Get-GtnhText $Title
    $script:Ui.EmptySubtitle.Text = Get-GtnhText $Subtitle
    $script:Ui.PlanHint.Text = Get-GtnhText $Hint
    $script:Ui.PlanFooterText.Text = Get-GtnhText 'Проверка ничего не записывает.'
    $script:Ui.StatsPanel.Visibility = [Windows.Visibility]::Collapsed
    $script:Ui.PlanGrid.ItemsSource = $null
    $script:Ui.IssuesGrid.ItemsSource = $null
    $script:Ui.ExecuteButton.IsEnabled = $false
}

function Update-ActionButtons {
    $busy = [bool]$script:State.Busy
    foreach ($name in @('SourceBox', 'BrowseSource', 'TargetBox', 'BrowseTarget', 'ProfileCombo', 'OpenRulesFolderButton', 'ReloadProfilesButton', 'PreviewButton', 'LanguageRuButton', 'LanguageEnButton')) {
        $script:Ui[$name].IsEnabled = (-not $busy)
    }
    $selectedProfile = $script:Ui.ProfileCombo.SelectedItem
    $script:Ui.ProfileActionButton.IsEnabled = (-not $busy) -and ($null -ne $selectedProfile) -and [bool]$selectedProfile.Valid
    $script:Ui.EditBaseButton.IsEnabled = (-not $busy) -and ($null -ne $selectedProfile) -and [bool]$selectedProfile.Valid -and [bool]$selectedProfile.IsBase
    $plan = $script:State.Plan
    $script:Ui.ExecuteButton.IsEnabled = (-not $busy) -and ($null -ne $plan) -and (-not [bool]$plan.HasErrors) -and ([int]$plan.ExecutableRuleCount -gt 0)
    $hasActive = ($null -ne $script:State.LatestActive)
    $script:Ui.RollbackButton.Visibility = if ($hasActive) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
    $script:Ui.RollbackButton.IsEnabled = (-not $busy) -and $hasActive
    Update-UiBottomBarVisibility
    $isPlanBusy = $busy -and ($null -ne $script:State.Worker) -and $script:State.Worker.Operation -eq 'plan'
    $cancelRequested = $isPlanBusy -and ($null -ne $script:State.Progress) -and [bool]$script:State.Progress['CancelRequested']
    $script:Ui.CancelScanButton.Visibility = if ($isPlanBusy) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
    $script:Ui.CancelScanButton.IsEnabled = $isPlanBusy -and (-not $cancelRequested)
}

function Update-ProfileDisplay {
    $item = $script:Ui.ProfileCombo.SelectedItem
    if ($null -eq $item) {
        $script:Ui.ProfileSummary.Text = Get-GtnhText 'Профили не найдены'
        $script:Ui.ProfileSummary.Foreground = $script:Palette.statusError
        $script:Ui.ProfileSummary.ToolTip = Get-GtnhText 'В папке profiles нет корректных профилей.'
        $script:Ui.ProfileActionButton.Content = Get-GtnhText 'Создать свой профиль…'
        $script:Ui.ProfileActionButton.ToolTip = $null
        $script:Ui.EditBaseButton.Visibility = [Windows.Visibility]::Collapsed
        return
    }
    if (-not [bool]$item.Valid) {
        $script:Ui.ProfileSummary.Text = Get-GtnhText ("Ошибка профиля: $($item.Error)")
        $script:Ui.ProfileSummary.Foreground = $script:Palette.statusError
        $script:Ui.ProfileSummary.ToolTip = [string]$item.Error
        $script:Ui.ProfileActionButton.Content = Get-GtnhText 'Свой профиль'
        $script:Ui.ProfileActionButton.ToolTip = Get-GtnhText 'Исправьте профиль и нажмите «Обновить».'
        $script:Ui.EditBaseButton.Visibility = [Windows.Visibility]::Collapsed
        return
    }
    $profile = $item.Profile
    if ([bool]$item.IsBase) {
        $script:Ui.ProfileSummary.Text = Get-GtnhText "wiki default · $($profile.EnabledRuleCount) правил"
        $script:Ui.ProfileActionButton.Content = Get-GtnhText 'Создать свой профиль…'
        $script:Ui.ProfileActionButton.ToolTip = Get-GtnhText 'Создать свой профиль на основе wiki default.'
        $script:Ui.EditBaseButton.Visibility = [Windows.Visibility]::Visible
        $script:Ui.EditBaseButton.ToolTip = Get-GtnhText 'Изменить правила базы. Изменения затронут все профили.'
    } else {
        $additions = @($profile.OwnRules).Count
        $script:Ui.ProfileSummary.Text = Get-GtnhText "База: wiki default ($($profile.BaseRuleCount)) · уникальных правил: $additions"
        $script:Ui.ProfileActionButton.Content = Get-GtnhText $(if ($additions -gt 0) { "Уникальные правила: $additions…" } else { 'Уникальные правила…' })
        $script:Ui.ProfileActionButton.ToolTip = Get-GtnhText 'Изменить уникальные правила. Правила базы здесь не изменяются.'
        $script:Ui.EditBaseButton.Visibility = [Windows.Visibility]::Collapsed
    }
    $script:Ui.ProfileSummary.Foreground = $script:Palette.statusInfo
    $script:Ui.ProfileSummary.ToolTip = if ([string]::IsNullOrWhiteSpace($profile.Description)) { $script:Ui.ProfileSummary.Text } else { Get-GtnhText $profile.Description }
}

function Update-ProfileList {
    param([string]$SelectPath)
    $wasSuppress = [bool]$script:State.Suppress
    $script:State.Suppress = $true
    try {
        $profiles = @(Get-GtnhProfiles -ProfileDirectory $script:ProfilesDir)
        $script:State.Profiles = $profiles
        $script:Ui.ProfileCombo.ItemsSource = $profiles
        $chosen = $null
        if (-not [string]::IsNullOrWhiteSpace($SelectPath)) {
            $wanted = $SelectPath
            try { $wanted = ConvertTo-GtnhFullPath $SelectPath } catch { }
            $chosen = @($profiles | Where-Object { [string]::Equals([string]$_.Path, $wanted, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)[0]
            if ($null -eq $chosen) { $chosen = $null }
        }
        if ($null -eq $chosen) {
            $chosen = @($profiles | Where-Object { $_.Valid -and $_.IsBase } | Select-Object -First 1)[0]
            if ($null -eq $chosen) { $chosen = $null }
        }
        if ($null -eq $chosen) {
            $chosen = @($profiles | Where-Object { $_.Valid } | Select-Object -First 1)[0]
            if ($null -eq $chosen) { $chosen = $null }
        }
        if ($null -eq $chosen -and $profiles.Count -gt 0) { $chosen = $profiles[0] }
        if ($null -ne $chosen) { $script:Ui.ProfileCombo.SelectedItem = $chosen }
        else { $script:Ui.ProfileCombo.SelectedIndex = -1 }
    } finally {
        $script:State.Suppress = $wasSuppress
    }
    if (-not $wasSuppress -and $null -ne $chosen -and [bool]$chosen.Valid) {
        Save-UiSelectedProfile -FileName ([string]$chosen.FileName)
    }
    Update-ProfileDisplay
}

function Refresh-HistoryState {
    $script:State.LatestActive = $null
    $targetText = $script:Ui.TargetBox.Text.Trim()
    if (-not [string]::IsNullOrWhiteSpace($targetText)) {
        $isFolder = $false
        try { $isFolder = Test-Path -LiteralPath $targetText -PathType Container } catch { $isFolder = $false }
        if ($isFolder) {
            try {
                $targetFull = ConvertTo-GtnhFullPath $targetText
                $runs = @(Get-GtnhHistory -BackupRoot $script:BackupRoot)
                $matching = @($runs | Where-Object { [string]::Equals([string]$_.targetRoot, $targetFull, [StringComparison]::OrdinalIgnoreCase) })
                if ($matching.Count -gt 0) {
                    $active = @($matching | Where-Object { $_.IsActive } | Select-Object -First 1)
                    if ($active.Count -gt 0) { $script:State.LatestActive = $active[0] }
                }
            } catch {
                Write-UiLog "Не удалось прочитать историю резервных копий: $($_.Exception.Message)"
            }
        }
    }
    if ($null -ne $script:State.LatestActive) {
        $a = $script:State.LatestActive
        $script:Ui.RollbackButton.ToolTip = Get-GtnhText 'Откатить миграцию от {0} · состояние: {1}' -Arguments @((Format-UiLocalTime ([string]$a.createdAtUtc)), (Get-GtnhText ([string]$a.StatusLabel)))
    } else {
        $script:Ui.RollbackButton.ToolTip = $null
    }
}

function Update-ProgressFromState {
    if (-not $script:State.Busy) { return }
    $p = $script:State.Progress
    if ($null -eq $p) { return }
    $script:Ui.BusyBar.Visibility = [Windows.Visibility]::Visible
    $determinate = [bool]$p['Determinate']
    $total = [int]$p['Total']
    if ($determinate -and $total -gt 0) {
        $script:Ui.BusyBar.IsIndeterminate = $false
        $script:Ui.BusyBar.Maximum = [double]$total
        $script:Ui.BusyBar.Value = [Math]::Min([double][int]$p['Done'], [double]$total)
    } else {
        $script:Ui.BusyBar.IsIndeterminate = $true
    }
    $detail = [string]$p['Detail']
    if ([bool]$p['CancelRequested']) { $detail = 'Останавливаю проверку…' }
    $detail = Get-GtnhText $detail
    if (-not [string]::IsNullOrWhiteSpace($detail)) {
        $script:Ui.StatusText.Text = $detail
        $script:Ui.StatusText.ToolTip = $detail
        $script:Ui.StatusText.Foreground = $script:Palette.statusBusy
    }
}

function Start-BackgroundOperation {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('plan', 'apply', 'rollback')][string]$Operation,
        [Parameter(Mandatory = $true)][hashtable]$Arguments,
        [Parameter(Mandatory = $true)][scriptblock]$OnCompleted
    )
    if ($script:State.Busy) { return }
    $sync = [hashtable]::Synchronized(@{
        Phase = 'starting'; Detail = 'Подготовка…'; Done = 0; Total = 0; Determinate = $false; CancelRequested = $false
    })
    $runspace = $null
    $ps = $null
    try {
        $runspace = [Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $runspace.ApartmentState = [Threading.ApartmentState]::MTA
        $runspace.Open()
        $ps = [PowerShell]::Create()
        $ps.Runspace = $runspace
        $worker = {
            param($ModulePath, $OperationName, $OperationArguments, $ProgressState)
            try {
                Import-Module $ModulePath -Force
                if ($OperationArguments.ContainsKey('Language')) { Set-GtnhLanguage ([string]$OperationArguments['Language']) }
                $data = $null
                switch ($OperationName) {
                    'plan' {
                        $data = New-GtnhPlan -SourceRoot $OperationArguments['SourceRoot'] -TargetRoot $OperationArguments['TargetRoot'] -ProfilePath $OperationArguments['ProfilePath'] -ProgressState $ProgressState
                    }
                    'apply' {
                        $data = Invoke-GtnhMigration -Plan $OperationArguments['Plan'] -BackupRoot $OperationArguments['BackupRoot'] -ProgressState $ProgressState
                    }
                    'rollback' {
                        $data = Invoke-GtnhRollback -RunDirectory $OperationArguments['RunDirectory'] -ProgressState $ProgressState
                    }
                    default { throw "Неизвестная фоновая операция: $OperationName" }
                }
                return [pscustomobject]@{ Ok = $true; Data = $data; Error = $null; ErrorKind = $null; ErrorIssues = $null }
            } catch {
                $issues = $null
                $kind = 'General'
                if ($_.Exception -is [System.OperationCanceledException] -or $_.Exception.InnerException -is [System.OperationCanceledException]) { $kind = 'Cancelled' }
                $dataDict = $_.Exception.Data
                if ($null -ne $dataDict) {
                    if ($dataDict.Contains('GtnhRollbackIssues')) { $issues = @($dataDict['GtnhRollbackIssues']) }
                    if ($dataDict.Contains('GtnhRollbackConflict')) { $kind = 'RollbackConflict' }
                }
                return [pscustomobject]@{ Ok = $false; Data = $null; Error = [string]$_.Exception.Message; ErrorKind = $kind; ErrorIssues = $issues }
            }
        }
        [void]$ps.AddScript($worker).AddArgument($script:ModulePath).AddArgument($Operation).AddArgument($Arguments).AddArgument($sync)
        $async = $ps.BeginInvoke()
        $script:State.Worker = [pscustomobject]@{
            PowerShell = $ps
            Runspace = $runspace
            Async = $async
            OnCompleted = $OnCompleted
            Operation = $Operation
        }
        $script:State.Progress = $sync
        $script:State.CloseAfterCancel = $false
        $script:State.Busy = $true
        $script:Ui.BusyBar.Visibility = [Windows.Visibility]::Visible
        $script:Ui.BusyBar.IsIndeterminate = $true
        $script:Ui.BusyBar.Value = 0
        $script:Ui.StatusText.Text = 'Подготовка…'
        $script:Ui.StatusText.Foreground = $script:Palette.statusBusy
        Update-ActionButtons
        $script:State.Timer.Start()
    } catch {
        if ($null -ne $ps) { try { $ps.Dispose() } catch { } }
        if ($null -ne $runspace) { try { $runspace.Close(); $runspace.Dispose() } catch { } }
        $script:State.Worker = $null
        $script:State.Busy = $false
        $script:Ui.BusyBar.Visibility = [Windows.Visibility]::Collapsed
        Update-ActionButtons
        throw
    }
}

function On-WorkerTimerTick {
    $worker = $script:State.Worker
    if ($null -eq $worker) {
        $script:State.Timer.Stop()
        return
    }
    if (-not $worker.Async.IsCompleted) {
        Update-ProgressFromState
        return
    }
    $script:State.Timer.Stop()
    $outcome = $null
    try {
        $output = @($worker.PowerShell.EndInvoke($worker.Async))
        $streamErrors = @($worker.PowerShell.Streams.Error)
        if ($streamErrors.Count -gt 0) {
            Write-UiLog ("Фоновая операция: " + (($streamErrors | ForEach-Object { $_.ToString() }) -join ' | '))
        }
        $candidate = $null
        if ($output.Count -gt 0) { $candidate = $output[$output.Count - 1] }
        if ($null -ne $candidate -and $null -ne $candidate.PSObject.Properties['Ok']) {
            $outcome = $candidate
        } else {
            $message = if ($streamErrors.Count -gt 0) { ($streamErrors | ForEach-Object { $_.Exception.Message }) -join "`n" } else { 'Фоновая операция завершилась без результата.' }
            $outcome = [pscustomobject]@{ Ok = $false; Data = $null; Error = $message; ErrorKind = 'Transport'; ErrorIssues = $null }
        }
    } catch {
        $outcome = [pscustomobject]@{ Ok = $false; Data = $null; Error = [string]$_.Exception.Message; ErrorKind = 'Transport'; ErrorIssues = $null }
    } finally {
        try { $worker.PowerShell.Dispose() } catch { }
        try { $worker.Runspace.Close(); $worker.Runspace.Dispose() } catch { }
    }
    $script:State.Worker = $null
    $script:State.Busy = $false
    $closeAfterCancel = [bool]$script:State.CloseAfterCancel
    $script:State.CloseAfterCancel = $false
    $script:Ui.BusyBar.IsIndeterminate = $false
    $script:Ui.BusyBar.Visibility = [Windows.Visibility]::Collapsed
    Update-ActionButtons
    if ($closeAfterCancel) {
        $script:Window.Close()
        return
    }
    try {
        & $worker.OnCompleted $outcome
    } catch {
        Write-UiLog ("Ошибка обработчика завершения: " + $_.Exception.ToString())
        Show-UiMessage ("Внутренняя ошибка интерфейса:`n" + $_.Exception.Message) 'GTNH Migrator' ([Windows.MessageBoxImage]::Error)
    }
    Update-ActionButtons
}

function Show-Plan {
    param([Parameter(Mandatory = $true)]$Plan)
    $script:State.Plan = $Plan
    $ruleResults = @($Plan.RuleResults | Where-Object { $_.Action -ne 'skip' -and $_.Action -ne 'error' })
    $issues = @($Plan.Issues)
    $hint = "Правил: $($Plan.ProfileRuleCount) · сравнение по правилам"
    if ([int]$Plan.CustomRuleCount -gt 0) { $hint += " · уникальных правил: $($Plan.CustomRuleCount)" }
    $script:Ui.PlanHint.Text = Get-GtnhText $hint
    $script:Ui.StatsPanel.Visibility = [Windows.Visibility]::Visible
    $script:Ui.StatAdd.Text = [string]$Plan.RuleCountAdd
    $script:Ui.StatReplace.Text = [string]$Plan.RuleCountReplace
    $script:Ui.StatSkip.Text = [string]$Plan.RuleCountSkip
    $script:Ui.StatUnchanged.Text = [string]$Plan.RuleCountUnchanged
    $script:Ui.StatErrors.Text = [string]$Plan.RuleErrorCount

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($result in $ruleResults) {
        $paletteKey = if ($result.Action -eq 'error') { 'issueError' } else { [string]$result.Action }
        $pal = $script:Palette[$paletteKey]
        if ($null -eq $pal) { $pal = $script:Palette['skip'] }
        $ruleText = Get-GtnhText ([string]$result.RuleTitle)
        $sourceLabel = if ([string]::IsNullOrEmpty([string]$result.Source)) { '.' } else { [string]$result.Source }
        $destLabel = if ([string]::IsNullOrEmpty([string]$result.Destination)) { '.' } else { [string]$result.Destination }
        $pathText = if ([string]::Equals($sourceLabel, $destLabel, [StringComparison]::OrdinalIgnoreCase)) { $sourceLabel } else { "$sourceLabel → $destLabel" }
        $rows.Add([pscustomobject]@{
            ActionLabel = Get-GtnhText ([string]$result.ActionLabel)
            ActionBackground = $pal.Bg
            ActionForeground = $pal.Fg
            RuleText = $ruleText
            PathText = $pathText
            ShowPath = (-not [string]::Equals($ruleText, $pathText, [StringComparison]::OrdinalIgnoreCase))
            IsFolder = Test-GtnhRuleSourceIsDirectory -SourceRoot ([string]$Plan.SourceRoot) -Source ([string]$result.Source)
            DetailsToolTip = Get-UiRuleDetailsToolTip -Result $result
        })
    }
    $script:Ui.PlanGrid.ItemsSource = @($rows.ToArray())

    $issueRows = New-Object System.Collections.Generic.List[object]
    foreach ($issue in $issues) {
        $pal = if ($issue.Severity -eq 'Error') { $script:Palette['issueError'] } else { $script:Palette['issueWarning'] }
        $label = if ($issue.Severity -eq 'Error') { 'Ошибка' } else { 'Предупреждение' }
        $ruleText = if ([string]::IsNullOrWhiteSpace([string]$issue.RuleId)) { '—' } else { [string]$issue.RuleId }
        $pathText = if ([string]::IsNullOrWhiteSpace([string]$issue.Path)) { '—' } else { [string]$issue.Path }
        $issueRows.Add([pscustomobject]@{
            SeverityLabel = Get-GtnhText $label
            SeverityBackground = $pal.Bg
            SeverityForeground = $pal.Fg
            RuleText = $ruleText
            PathText = $pathText
            Message = Get-GtnhIssueText -Issue $issue
        })
    }
    $script:Ui.IssuesGrid.ItemsSource = @($issueRows.ToArray())

    $script:Ui.FilesTab.Header = Get-GtnhText "Правила ($($ruleResults.Count))"
    $script:Ui.IssuesTab.Header = Get-GtnhText "Проблемы ($($issues.Count))"
    $script:Ui.FilesEmptyText.Visibility = if ($ruleResults.Count -eq 0) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
    $script:Ui.IssuesEmptyText.Visibility = if ($issues.Count -eq 0) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
    $script:Ui.EmptyState.Visibility = [Windows.Visibility]::Collapsed
    $script:Ui.PlanTabs.Visibility = [Windows.Visibility]::Visible
    if ($Plan.ErrorCount -gt 0 -or $ruleResults.Count -eq 0) {
        $script:Ui.PlanTabs.SelectedItem = $script:Ui.IssuesTab
    } else {
        $script:Ui.PlanTabs.SelectedItem = $script:Ui.FilesTab
    }

    $warningTail = if ($Plan.WarningCount -gt 0) { " · предупреждений: $($Plan.WarningCount)" } else { '' }
    if ($Plan.ErrorCount -gt 0) {
        $script:Ui.PlanFooterText.Text = Get-GtnhText "Правил с ошибками: $($Plan.RuleErrorCount) · ошибок проверки: $($Plan.ErrorCount)$warningTail — выполнение заблокировано."
        Set-UiStatus "Ошибок: $($Plan.ErrorCount)$warningTail." 'Error'
    } elseif ($Plan.ExecutableRuleCount -eq 0) {
        $script:Ui.PlanFooterText.Text = Get-GtnhText "Изменений нет$warningTail."
        Set-UiStatus "Изменений нет$warningTail." $(if ($Plan.WarningCount -gt 0) { 'Warning' } else { 'Info' })
    } else {
        $script:Ui.PlanFooterText.Text = Get-GtnhText "Правил к переносу: $($Plan.ExecutableRuleCount) · $(Format-GtnhSize ([long]$Plan.BytesToCopy)) · резервная копия: $(Format-GtnhSize ([long]$Plan.BytesToBackup))$warningTail."
        $kind = if ($Plan.WarningCount -gt 0) { 'Warning' } else { 'Info' }
        Set-UiStatus "План готов$warningTail." $kind
    }
    Update-ActionButtons
}

function Select-UiFolder {
    param([string]$Title, [string]$Initial, [Windows.Window]$OwnerWindow = $null)
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = Get-GtnhText $Title
    $dialog.ShowNewFolderButton = $false
    if ($null -ne $dialog.GetType().GetProperty('UseDescriptionForTitle')) { $dialog.UseDescriptionForTitle = $true }
    if (-not [string]::IsNullOrWhiteSpace($Initial)) {
        try { if ([IO.Directory]::Exists($Initial)) { $dialog.SelectedPath = $Initial } } catch { }
    }
    $result = $dialog.ShowDialog()
    if ($result -eq [Windows.Forms.DialogResult]::OK) { return $dialog.SelectedPath }
    return $null
}

function Show-ProfilesFolderWindow {
    $window = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ProfilesFolderWindow.xaml'), [Text.Encoding]::UTF8))
    $window.Owner = $script:Window
    $window.Icon = $script:Window.Icon
    $ui = @{}
    foreach ($name in @('PathBox', 'FilesGrid', 'SummaryText', 'DoneButton')) {
        $control = $window.FindName($name)
        if ($null -eq $control) { throw "В XAML ProfilesFolderWindow не найден элемент $name." }
        $ui[$name] = $control
    }
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($file in @([IO.Directory]::GetFiles($script:ProfilesDir, '*.json') | Sort-Object)) {
        $info = [IO.FileInfo]::new($file)
        $rows.Add([pscustomobject]@{
            Name         = $info.Name
            SizeText     = Format-GtnhSize ([long]$info.Length)
            ModifiedText = $info.LastWriteTime.ToString('dd.MM.yyyy HH:mm')
        })
    }
    $ui.PathBox.Text = $script:ProfilesDir
    $ui.FilesGrid.ItemsSource = $rows.ToArray()
    $ui.SummaryText.Text = Get-GtnhText "JSON-файлов: $($rows.Count) · файлы можно редактировать вручную, затем нажмите «Обновить» в главном окне."
    $ui.DoneButton.Add_Click({ $window.Close() })
    Translate-GtnhWpfTree $window
    [void]$window.ShowDialog()
}

function Request-PlanCancellation {
    if (-not [bool]$script:State.Busy) { return }
    $worker = $script:State.Worker
    if ($null -eq $worker -or $worker.Operation -ne 'plan') { return }
    if ($null -ne $script:State.Progress) { $script:State.Progress['CancelRequested'] = $true }
    $script:Ui.CancelScanButton.IsEnabled = $false
    Set-UiStatus 'Останавливаю проверку…' 'Busy'
}

function Switch-UiLanguage {
    param([Parameter(Mandatory = $true)][string]$Code)
    if ($script:State.Busy -or (Get-GtnhLanguage) -eq $Code) { return }
    Save-UiLanguage -Code $Code
    Set-GtnhLanguage $Code
    $script:UiLanguageRestart = $true
    $script:Window.Close()
}

function Register-UiEvents {
    $onInputChanged = {
        if ($script:State.Suppress -or $script:State.Busy) { return }
        if ($null -ne $script:State.Plan) {
            Reset-PlanView -Hint 'Параметры изменены.'
            Set-UiStatus 'Параметры изменены.' 'Info'
        }
        Refresh-HistoryState
        Update-ActionButtons
    }
    $script:Ui.SourceBox.Add_TextChanged($onInputChanged)
    $script:Ui.TargetBox.Add_TextChanged($onInputChanged)
    $script:Ui.ProfileCombo.Add_SelectionChanged({
        if ($script:State.Suppress -or $script:State.Busy) { return }
        $selectedItem = $script:Ui.ProfileCombo.SelectedItem
        if ($null -ne $selectedItem -and [bool]$selectedItem.Valid) {
            Save-UiSelectedProfile -FileName ([string]$selectedItem.FileName)
        }
        Update-ProfileDisplay
        if ($null -ne $script:State.Plan) {
            Reset-PlanView -Hint 'Профиль изменён.'
            Set-UiStatus 'Профиль изменён.' 'Info'
        }
        Update-ActionButtons
    })

    $script:Ui.BrowseSource.Add_Click({
        $initial = $script:Ui.SourceBox.Text
        if ([string]::IsNullOrWhiteSpace($initial)) { $initial = $script:Ui.TargetBox.Text }
        $chosen = Select-UiFolder -Title 'Папка .minecraft старого инстанса' -Initial $initial -OwnerWindow $script:Window
        if ([string]::IsNullOrWhiteSpace($chosen)) { return }
        try { $chosen = Resolve-GtnhMinecraftRoot $chosen } catch {
            Show-UiMessage ([string]$_.Exception.Message) 'Нужна папка .minecraft' ([Windows.MessageBoxImage]::Warning)
            return
        }
        $script:Ui.SourceBox.Text = $chosen
    })
    $script:Ui.BrowseTarget.Add_Click({
        $initial = $script:Ui.TargetBox.Text
        if ([string]::IsNullOrWhiteSpace($initial)) { $initial = $script:Ui.SourceBox.Text }
        $chosen = Select-UiFolder -Title 'Папка .minecraft нового инстанса' -Initial $initial -OwnerWindow $script:Window
        if ([string]::IsNullOrWhiteSpace($chosen)) { return }
        try { $chosen = Resolve-GtnhMinecraftRoot $chosen } catch {
            Show-UiMessage ([string]$_.Exception.Message) 'Нужна папка .minecraft' ([Windows.MessageBoxImage]::Warning)
            return
        }
        $script:Ui.TargetBox.Text = $chosen
    })

    $script:Ui.ProfileActionButton.Add_Click({
        if ($script:State.Busy) { return }
        try { $changed = Invoke-ProfileAction } catch {
            Write-UiLog ("Ошибка редактора профиля: " + $_.Exception.ToString() + "`n" + $_.ScriptStackTrace)
            Show-UiMessage ("Ошибка редактора профиля:`n" + $_.Exception.Message) 'Профиль' ([Windows.MessageBoxImage]::Error)
            return
        }
        if ($changed) {
            if ($null -ne $script:State.Plan) { Reset-PlanView -Hint 'Профиль изменён.' }
            Set-UiStatus 'Профиль обновлён.' 'Info'
            Update-ActionButtons
        }
    })
    $script:Ui.EditBaseButton.Add_Click({
        if ($script:State.Busy) { return }
        $item = $script:Ui.ProfileCombo.SelectedItem
        if ($null -eq $item -or -not [bool]$item.Valid -or -not [bool]$item.IsBase) { return }
        try { $changed = Show-BaseProfileEditor -ProfileItem $item } catch {
            Write-UiLog ("Ошибка редактора базы: " + $_.Exception.ToString() + "`n" + $_.ScriptStackTrace)
            Show-UiMessage ("Ошибка редактора базы:`n" + $_.Exception.Message) 'База wiki default' ([Windows.MessageBoxImage]::Error)
            return
        }
        if ($changed) {
            Update-ProfileList -SelectPath ([string]$item.Path)
            if ($null -ne $script:State.Plan) { Reset-PlanView -Hint 'База изменена.' }
            Set-UiStatus 'База wiki default обновлена.' 'Info'
            Update-ActionButtons
        }
    })
    $script:Ui.OpenRulesFolderButton.Add_Click({
        try { Show-ProfilesFolderWindow } catch {
            Write-UiLog ("Ошибка окна профилей: " + $_.Exception.ToString() + "`n" + $_.ScriptStackTrace)
            Show-UiMessage ("Не удалось показать профили:`n" + $_.Exception.Message) 'Профили' ([Windows.MessageBoxImage]::Error)
        }
    })
    $script:Ui.ReloadProfilesButton.Add_Click({
        if ($script:State.Busy) { return }
        $current = $script:Ui.ProfileCombo.SelectedItem
        $selectPath = if ($null -ne $current) { [string]$current.Path } else { '' }
        Update-ProfileList -SelectPath $selectPath
        Reset-PlanView
        Refresh-HistoryState
        Set-UiStatus 'Список обновлён.' 'Info'
        Update-ActionButtons
    })

    $script:Ui.CancelScanButton.Add_Click({
        if ($script:State.Busy) { Request-PlanCancellation }
    })

    $script:Ui.LanguageRuButton.Add_Click({ Switch-UiLanguage -Code 'ru_RU' })
    $script:Ui.LanguageEnButton.Add_Click({ Switch-UiLanguage -Code 'en_US' })

    $script:Ui.PreviewButton.Add_Click({
        if ($script:State.Busy) { return }
        $source = $script:Ui.SourceBox.Text.Trim()
        $target = $script:Ui.TargetBox.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($source)) {
            Show-UiMessage 'Укажите папку .minecraft старого инстанса.' 'Нужна папка .minecraft' ([Windows.MessageBoxImage]::Information)
            $script:Ui.SourceBox.Focus()
            return
        }
        if ([string]::IsNullOrWhiteSpace($target)) {
            Show-UiMessage 'Укажите папку .minecraft нового инстанса.' 'Нужна папка .minecraft' ([Windows.MessageBoxImage]::Information)
            $script:Ui.TargetBox.Focus()
            return
        }
        try { $source = Resolve-GtnhMinecraftRoot $source } catch {
            Show-UiMessage ([string]$_.Exception.Message) 'Нужна папка .minecraft' ([Windows.MessageBoxImage]::Warning)
            $script:Ui.SourceBox.Focus()
            return
        }
        try { $target = Resolve-GtnhMinecraftRoot $target } catch {
            Show-UiMessage ([string]$_.Exception.Message) 'Нужна папка .minecraft' ([Windows.MessageBoxImage]::Warning)
            $script:Ui.TargetBox.Focus()
            return
        }
        if (-not [string]::Equals($source, $script:Ui.SourceBox.Text.Trim(), [StringComparison]::OrdinalIgnoreCase)) { $script:Ui.SourceBox.Text = $source }
        if (-not [string]::Equals($target, $script:Ui.TargetBox.Text.Trim(), [StringComparison]::OrdinalIgnoreCase)) { $script:Ui.TargetBox.Text = $target }
        $item = $script:Ui.ProfileCombo.SelectedItem
        if ($null -eq $item -or -not [bool]$item.Valid) {
            $detail = if ($null -ne $item) { "`n`n$($item.Error)" } else { '' }
            Show-UiMessage ("Выберите корректный профиль.$detail") 'Профиль' ([Windows.MessageBoxImage]::Warning)
            return
        }
        Reset-PlanView
        $args = @{ SourceRoot = $source; TargetRoot = $target; ProfilePath = [string]$item.Path; Language = (Get-GtnhLanguage) }
        Start-BackgroundOperation -Operation 'plan' -Arguments $args -OnCompleted {
            param($outcome)
            if ($outcome.ErrorKind -eq 'Cancelled') {
                Reset-PlanView -Hint 'Проверка отменена.'
                Set-UiStatus 'Проверка отменена.' 'Info'
                return
            }
            if (-not $outcome.Ok) {
                Reset-PlanView -Hint 'План не построен.'
                Set-UiStatus 'План не построен.' 'Error'
                Show-UiMessage ("Не удалось построить план.`n`n" + $outcome.Error) 'План не построен' ([Windows.MessageBoxImage]::Error)
                return
            }
            Show-Plan $outcome.Data
        }
    })

    $script:Ui.ExecuteButton.Add_Click({
        if ($script:State.Busy) { return }
        $plan = $script:State.Plan
        if ($null -eq $plan -or $plan.HasErrors -or $plan.ExecutableRuleCount -eq 0) { return }
        $message = @(
            'Выполнить миграцию?'
            ''
            "Правил к переносу: $($plan.ExecutableRuleCount)"
            "  добавить: $($plan.RuleCountAdd)"
            "  заменить или дополнить: $($plan.RuleCountReplace)"
            "  пропустить: $($plan.RuleCountSkip)"
            "  без изменений: $($plan.RuleCountUnchanged)"
            ''
            "Объём копирования: $(Format-GtnhSize ([long]$plan.BytesToCopy))"
            "Резервная копия заменяемых файлов: $(Format-GtnhSize ([long]$plan.BytesToBackup))"
            ''
            'Правила-папки переносятся целиком. Исходная папка не изменится.'
            'Заменяемые файлы будут сохранены в резервной копии.'
            'Перед продолжением убедитесь, что игра закрыта.'
            ''
            'Продолжить?'
        ) -join "`n"
        if (-not (Show-UiConfirm -Text $message -Title 'Подтверждение миграции')) { return }
        $arguments = @{ Plan = $plan; BackupRoot = $script:BackupRoot; Language = (Get-GtnhLanguage) }
        Start-BackgroundOperation -Operation 'apply' -Arguments $arguments -OnCompleted {
            param($outcome)
            if (-not $outcome.Ok) {
                Reset-PlanView -Hint 'Миграция не выполнена.'
                Refresh-HistoryState
                Update-ActionButtons
                Set-UiStatus 'Ошибка миграции.' 'Error'
                Show-UiMessage ("Не удалось выполнить миграцию.`n`n" + $outcome.Error) 'Ошибка миграции' ([Windows.MessageBoxImage]::Error)
                return
            }
            $r = $outcome.Data
            if ($r.NoChanges) {
                Reset-PlanView
                Set-UiStatus 'Изменений нет.' 'Info'
                return
            }
            $changedRules = [int]$r.RulesChanged
            Reset-PlanView -Title 'Готово' -Subtitle "Затронуто правил: $changedRules"
            Refresh-HistoryState
            Update-ActionButtons
            Set-UiStatus "Готово: правил затронуто — $changedRules." 'Success'
            $doneText = @(
                'Миграция завершена.'
                ''
                "Затронуто правил: $changedRules"
                "Скопировано: $(Format-GtnhSize ([long]$r.BytesCopied))"
                ''
                "Резервная копия:`n$($r.RunDirectory)"
            ) -join "`n"
            Show-UiMessage $doneText 'Миграция завершена' ([Windows.MessageBoxImage]::Information)
        }
    })

    $script:Ui.RollbackButton.Add_Click({
        if ($script:State.Busy) { return }
        Refresh-HistoryState
        $run = $script:State.LatestActive
        if ($null -eq $run) {
            Update-ActionButtons
            return
        }
        $when = Format-UiLocalTime ([string]$run.createdAtUtc)
        if ($run.status -eq 'completed') {
            $message = "Откатить миграцию от ${when}?`n`nДобавленные файлы будут удалены, заменённые — восстановлены.`nИзменённые после миграции файлы блокируют откат.`n`nПродолжить?"
        } else {
            $message = "Миграция от $when не завершена ($($run.StatusLabel)).`n`nВосстановить файлы по журналу?`n`nПродолжить?"
        }
        if (-not (Show-UiConfirm -Text $message -Title 'Откат миграции')) { return }
        $arguments = @{ RunDirectory = [string]$run.RunDirectory; Language = (Get-GtnhLanguage) }
        Start-BackgroundOperation -Operation 'rollback' -Arguments $arguments -OnCompleted {
            param($outcome)
            if (-not $outcome.Ok) {
                Reset-PlanView -Hint 'Откат не выполнен.'
                Refresh-HistoryState
                Update-ActionButtons
                Set-UiStatus 'Откат не выполнен.' 'Error'
                Show-UiMessage ("Не удалось выполнить откат.`n`n" + $outcome.Error) 'Откат не выполнен' ([Windows.MessageBoxImage]::Error)
                return
            }
            $r = $outcome.Data
            $title = if ($r.AlreadyRolledBack) { 'Уже откатано' } else { 'Откат выполнен' }
            Reset-PlanView -Title $title -Subtitle "Восстановлено: $($r.Restored) · удалено: $($r.Removed)"
            Refresh-HistoryState
            Update-ActionButtons
            Set-UiStatus "Откат выполнен: +$($r.Restored) / -$($r.Removed)." 'Success'
            $lines = @(
                'Откат завершён.'
                ''
                "Восстановлено: $($r.Restored)"
                "Удалено: $($r.Removed)"
            )
            if (@($r.LeftoverDirectories).Count -gt 0) {
                $lines += ''
                $lines += 'Оставлены непустые папки:'
                $lines += (@($r.LeftoverDirectories) -join "`n")
            }
            Show-UiMessage ($lines -join "`n") 'Откат завершён' ([Windows.MessageBoxImage]::Information)
        }
    })

    $script:Window.Add_Closing({
        param($sender, $eventArgs)
        if ($script:State.Busy) {
            $eventArgs.Cancel = $true
            $worker = $script:State.Worker
            if ($null -ne $worker -and $worker.Operation -eq 'plan') {
                if ([bool]$script:State.CloseAfterCancel) { return }
                $text = "Идёт проверка файлов.`n`nОстановить проверку и закрыть приложение?"
                if (Show-UiConfirm -Text $text -Title 'Проверка выполняется') {
                    $script:State.CloseAfterCancel = $true
                    Request-PlanCancellation
                }
            } else {
                Show-UiMessage 'Дождитесь завершения операции.' 'Операция выполняется' ([Windows.MessageBoxImage]::Information)
            }
        }
        if (-not [bool]$eventArgs.Cancel) { Save-UiPaths }
    })
}

function Initialize-Ui {
    $script:State = @{
        Busy = $false
        Plan = $null
        Profiles = @()
        LatestActive = $null
        Suppress = $false
        Worker = $null
        Progress = $null
        Timer = $null
        CloseAfterCancel = $false
    }
    $script:UiSettings = Read-UiSettings
    Initialize-UiPalette
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(80)
    $timer.Add_Tick({ On-WorkerTimerTick })
    $script:State.Timer = $timer

    $script:State.Suppress = $true
    try {
        $initialSourceText = [string]$script:InitialSource
        if ([string]::IsNullOrWhiteSpace($initialSourceText)) { $initialSourceText = [string]$script:UiSettings.sourceRoot }
        $initialTargetText = [string]$script:InitialTarget
        if ([string]::IsNullOrWhiteSpace($initialTargetText)) { $initialTargetText = [string]$script:UiSettings.targetRoot }
        if (-not [string]::IsNullOrWhiteSpace($initialSourceText)) { $script:Ui.SourceBox.Text = $initialSourceText }
        if (-not [string]::IsNullOrWhiteSpace($initialTargetText)) { $script:Ui.TargetBox.Text = $initialTargetText }
    } finally {
        $script:State.Suppress = $false
    }
    Update-UiLanguageButtons
    $initialSelection = [string]$script:InitialProfile
    if ([string]::IsNullOrWhiteSpace($initialSelection)) {
        $savedProfileFile = Get-UiSavedProfileFile
        if (-not [string]::IsNullOrWhiteSpace($savedProfileFile)) {
            $initialSelection = Join-GtnhFullPath -Root $script:ProfilesDir -Relative $savedProfileFile
        }
    }
    Update-ProfileList -SelectPath $initialSelection
    Reset-PlanView
    Refresh-HistoryState
    Update-ActionButtons
    Set-UiStatus '' 'Info'
}

$requestedLanguage = [string]$Language
if ([string]::IsNullOrWhiteSpace($requestedLanguage)) { $requestedLanguage = Get-UiSavedLanguage }
if ([string]::IsNullOrWhiteSpace($requestedLanguage)) { $requestedLanguage = 'ru_RU' }
try { Set-GtnhLanguage $requestedLanguage } catch { Set-GtnhLanguage 'ru_RU' }

while ($true) {
    try {
        $script:Window = Initialize-MainWindow
        Register-UiEvents
        Initialize-Ui
        [void]$script:Window.ShowDialog()
        if (-not [bool]$script:UiLanguageRestart) { break }
        $script:InitialSource = $script:Ui.SourceBox.Text.Trim()
        $script:InitialTarget = $script:Ui.TargetBox.Text.Trim()
        $selectedProfile = $script:Ui.ProfileCombo.SelectedItem
        $script:InitialProfile = if ($null -ne $selectedProfile) { [string]$selectedProfile.Path } else { '' }
        $script:UiLanguageRestart = $false
    } catch {
        $errorText = $_.Exception.ToString()
        Write-UiLog ("Критическая ошибка интерфейса: " + $errorText)
        try {
            $message = "Ошибка GTNH Migrator.`n`n$($_.Exception.Message)`n`nПодробности записаны в:`n$(Join-Path $env:LOCALAPPDATA 'GTNH-Migrator\logs\ui.log')"
            [void][Windows.MessageBox]::Show($message, 'GTNH Migrator', [Windows.MessageBoxButton]::OK, [Windows.MessageBoxImage]::Error)
        } catch { }
        exit 1
    }
}
