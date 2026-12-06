# Addon Updater for Jerri-Lynn's WoW addons (Codex, Stat Rank, Combo Compare)
# Reads manifest.json from the xpertrail-sean/wow-addons GitHub repository and installs
# newer versions into the WoW Forever and Retail AddOns folders.
# Works with the Windows PowerShell 5.1 that comes with Windows 10 and 11.

$UpdaterVersion = '1.3'
$RepoBase = 'https://raw.githubusercontent.com/xpertrail-sean/wow-addons/main'

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Hide the PowerShell console window that sits behind the updater (v1.1).
try {
    Add-Type -Namespace AU -Name Win -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@
    $h = [AU.Win]::GetConsoleWindow()
    if ($h -ne [IntPtr]::Zero) { [void][AU.Win]::ShowWindow($h, 0) }
} catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

$ConfigDir  = Join-Path $env:APPDATA 'AddonUpdater'
$ConfigFile = Join-Path $ConfigDir 'config.json'
$TempDir    = Join-Path $env:TEMP 'AddonUpdater'
$ClientInfo = [ordered]@{ forever = 'WoW Forever'; retail = 'Retail' }

# ---------- Colours (CurseForge style: dark grey with orange accent, v1.3) ----------
$cBack    = [Drawing.Color]::FromArgb(24, 24, 27)
$cPanel   = [Drawing.Color]::FromArgb(36, 36, 41)
$cHeader  = [Drawing.Color]::FromArgb(30, 30, 34)
$cBanner  = [Drawing.Color]::FromArgb(13, 13, 15)
$cBorder  = [Drawing.Color]::FromArgb(70, 70, 78)
$cAccent  = [Drawing.Color]::FromArgb(241, 100, 54)
$cHeading = [Drawing.Color]::FromArgb(245, 245, 247)
$cText    = [Drawing.Color]::FromArgb(225, 225, 230)
$cMuted   = [Drawing.Color]::FromArgb(150, 150, 160)
$cGreen   = [Drawing.Color]::FromArgb(76, 201, 120)
$cOrange  = [Drawing.Color]::FromArgb(241, 100, 54)
$cGrey    = [Drawing.Color]::FromArgb(110, 110, 118)

# ---------- Config ----------
function Get-Config {
    if (Test-Path $ConfigFile) {
        try { return (Get-Content $ConfigFile -Raw | ConvertFrom-Json) } catch { }
    }
    return [pscustomobject]@{ forever = ''; retail = ''; firstRunDone = $false }
}

function Save-Config($cfg) {
    if (-not (Test-Path $ConfigDir)) { New-Item -ItemType Directory -Path $ConfigDir | Out-Null }
    $cfg | ConvertTo-Json | Set-Content -Path $ConfigFile -Encoding UTF8
}

function Find-ClientFolder($client) {
    $sub = "_${client}_"
    $roots = @()
    if (${env:ProgramFiles(x86)}) { $roots += Join-Path ${env:ProgramFiles(x86)} 'World of Warcraft' }
    if ($env:ProgramFiles) { $roots += Join-Path $env:ProgramFiles 'World of Warcraft' }
    foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        $r = $d.Root
        $roots += (Join-Path $r 'World of Warcraft'), (Join-Path $r 'Games\World of Warcraft'),
                  (Join-Path $r 'Program Files (x86)\World of Warcraft'), (Join-Path $r 'Program Files\World of Warcraft')
    }
    foreach ($r in ($roots | Select-Object -Unique)) {
        $p = Join-Path $r $sub
        if (Test-Path (Join-Path $p 'Interface')) { return $p }
        if (Test-Path $p) { return $p }
    }
    return ''
}

function Get-AddOnsDir($cfg, $client) {
    $root = $cfg.$client
    if (-not $root) { return $null }
    if (-not (Test-Path $root)) { return $null }
    $dir = Join-Path $root 'Interface\AddOns'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    return $dir
}

# ---------- Versions ----------
function Get-InstalledVersion($addonsDir, $folder) {
    $toc = Join-Path $addonsDir "$folder\$folder.toc"
    if (-not (Test-Path $toc)) { return $null }
    foreach ($line in (Get-Content $toc)) {
        if ($line -match '^##\s*Version:\s*(.+?)\s*$') { return $Matches[1] }
    }
    return '?'
}

function Test-Newer($latest, $installed) {
    if (-not $installed) { return $true }
    if ($installed -eq '?') { return $true }
    try {
        $l = [version](Format-Ver $latest); $i = [version](Format-Ver $installed)
        if ($l -gt $i) { return $true }
        # Same numbers but a different label (e.g. 4.1 vs J4.1): reinstall so the labels match.
        if ($l -eq $i -and ([string]$latest).Trim() -ne ([string]$installed).Trim()) { return $true }
        return $false
    }
    catch { return $latest -ne $installed }
}

function Format-Ver($v) {
    $parts = @(($v -replace '[^0-9.]', '').Split('.') | Where-Object { $_ -ne '' })
    while ($parts.Count -lt 2) { $parts += '0' }
    return ($parts -join '.')
}

# ---------- Network ----------
function Get-Manifest {
    $url = "$RepoBase/manifest.json?nocache=$([DateTime]::UtcNow.Ticks)"
    $json = (Invoke-WebRequest -Uri $url -UseBasicParsing -Headers @{ 'Cache-Control' = 'no-cache' }).Content
    return ($json | ConvertFrom-Json)
}

function Get-RemoteFile($relPath, $outFile) {
    $escaped = (($relPath -split '/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/'
    $url = "$RepoBase/$escaped"
    Invoke-WebRequest -Uri $url -OutFile $outFile -UseBasicParsing
}

# ---------- Install ----------
function Test-WowRunning {
    return [bool](Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^Wow' })
}

function Install-Addon($addon, $addonsDir) {
    if (-not (Test-Path $TempDir)) { New-Item -ItemType Directory -Path $TempDir | Out-Null }
    $zip = Join-Path $TempDir ("{0}-{1}.zip" -f $addon.id, $addon.version)
    if (-not (Test-Path $zip)) { Get-RemoteFile $addon.zip $zip }
    $unpack = Join-Path $TempDir ("{0}-{1}" -f $addon.id, $addon.version)
    if (Test-Path $unpack) { Remove-Item $unpack -Recurse -Force }
    Expand-Archive -Path $zip -DestinationPath $unpack -Force
    foreach ($folder in $addon.folders) {
        $src = Join-Path $unpack $folder
        if (-not (Test-Path $src)) { throw "The download for $($addon.name) is missing the $folder folder." }
        $dst = Join-Path $addonsDir $folder
        if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
        Copy-Item $src -Destination $dst -Recurse -Force
    }
    foreach ($old in @($addon.remove)) {
        if (-not $old) { continue }
        $p = Join-Path $addonsDir $old
        if (Test-Path $p) { Remove-Item $p -Recurse -Force }
    }
}

# ---------- Where the updater lives ----------
# The updater keeps its own copy in the user's AppData folder, which is always writable,
# so it can replace itself during a self-update wherever the zip was first unpacked (v1.2).
$AppDir    = Join-Path $env:LOCALAPPDATA 'AddonUpdater'
$AppScript = Join-Path $AppDir 'AddonUpdater.ps1'

# ---------- Launchers (start with no console window) ----------
# conhost.exe --headless runs PowerShell with no visible console at all, and skips Windows Terminal.
$Conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
$PsArgs  = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$AppScript`""

function Start-Self {
    if (Test-Path $Conhost) {
        Start-Process -FilePath $Conhost -ArgumentList "--headless powershell.exe $PsArgs" -WorkingDirectory $AppDir -WindowStyle Hidden
    } else {
        Start-Process -FilePath 'powershell.exe' -ArgumentList $PsArgs -WorkingDirectory $AppDir -WindowStyle Hidden
    }
}

function Set-ShortcutTarget($lnk) {
    if (Test-Path $Conhost) {
        $lnk.TargetPath = $Conhost
        $lnk.Arguments = "--headless powershell.exe $PsArgs"
    } else {
        $lnk.TargetPath = 'powershell.exe'
        $lnk.Arguments = $PsArgs
    }
    $lnk.WorkingDirectory = $AppDir
    $lnk.WindowStyle = 7
}

function Get-LauncherText {
    if (Test-Path $Conhost) { $run = "start `"`" conhost.exe --headless powershell.exe $PsArgs" }
    else { $run = "start `"`" powershell.exe $PsArgs" }
    return "@echo off`r`nrem Opens the Addon Updater window.`r`n$run`r`n"
}

function Write-Launcher($folder) {
    try {
        $cmd = Join-Path $folder 'Addon Updater.cmd'
        $want = Get-LauncherText
        $have = ''
        if (Test-Path $cmd) { $have = [IO.File]::ReadAllText($cmd) }
        if ($have -ne $want) { [IO.File]::WriteAllText($cmd, $want, [Text.Encoding]::ASCII) }
    } catch { }
}

function Repair-Launchers {
    # Point the .cmd files and an existing desktop shortcut at the AppData copy, with no console window.
    Write-Launcher $AppDir
    if ($PSScriptRoot -and $PSScriptRoot -ne $AppDir) { Write-Launcher $PSScriptRoot }
    try {
        $path = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Addon Updater.lnk'
        if (Test-Path $path) {
            $ws = New-Object -ComObject WScript.Shell
            $lnk = $ws.CreateShortcut($path)
            if (-not $lnk.Arguments -or -not $lnk.Arguments.Contains($AppScript) -or ((Test-Path $Conhost) -and $lnk.TargetPath -notlike '*conhost.exe')) {
                Set-ShortcutTarget $lnk
                $lnk.Save()
            }
        }
    } catch { }
}


# ---------- Desktop shortcut ----------
function New-DesktopShortcut {
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Addon Updater.lnk'))
    Set-ShortcutTarget $lnk
    $icon = ''
    foreach ($c in @($script:cfg.retail, $script:cfg.forever)) {
        if ($c) {
            $exe = Join-Path (Split-Path $c -Parent) 'World of Warcraft Launcher.exe'
            if (Test-Path $exe) { $icon = $exe; break }
        }
    }
    if ($icon) { $lnk.IconLocation = "$icon,0" }
    $lnk.Description = 'Update Codex, Stat Rank and Combo Compare'
    $lnk.Save()
}

# First run from the unzipped folder: copy into AppData, fix the launchers, and reopen from there.
# ADDONUPDATER_RELAUNCH stops it looping if the paths ever compare differently.
if ($PSCommandPath -ne $AppScript -and -not $env:ADDONUPDATER_RELAUNCH) {
    try {
        if (-not (Test-Path $AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force | Out-Null }
        Copy-Item -Path $PSCommandPath -Destination $AppScript -Force
        $script:cfg = Get-Config
        $desk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Addon Updater.lnk'
        if (-not (Test-Path $desk)) { try { New-DesktopShortcut } catch { } }
        Repair-Launchers
        $env:ADDONUPDATER_RELAUNCH = '1'
        Start-Self
        exit
    } catch { }
}

# ---------- UI ----------
$font      = New-Object Drawing.Font('Segoe UI', 10)
$fontBold  = New-Object Drawing.Font('Segoe UI Semibold', 10)
$fontTitle = New-Object Drawing.Font('Segoe UI Semibold', 18)

$form = New-Object Windows.Forms.Form
$form.Text = "Addon Updater v$UpdaterVersion"
$form.ClientSize = New-Object Drawing.Size(720, 520)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.BackColor = $cBack
$form.ForeColor = $cText
$form.Font = $font

$banner = New-Object Windows.Forms.Panel
$banner.SetBounds(0, 0, 720, 64)
$banner.BackColor = $cBanner
$form.Controls.Add($banner)

$title = New-Object Windows.Forms.Label
$title.Text = 'Addon Updater'
$title.Font = $fontTitle
$title.ForeColor = $cHeading
$title.BackColor = $cBanner
$title.SetBounds(20, 12, 400, 40)
$banner.Controls.Add($title)

$sub = New-Object Windows.Forms.Label
$sub.Text = 'Codex  |  Stat Rank  |  Combo Compare'
$sub.ForeColor = $cMuted
$sub.BackColor = $cBanner
$sub.TextAlign = 'MiddleRight'
$sub.SetBounds(380, 22, 320, 24)
$banner.Controls.Add($sub)

$lastChecked = New-Object Windows.Forms.Label
$lastChecked.ForeColor = $cMuted
$lastChecked.SetBounds(20, 76, 400, 24)
$lastChecked.Text = 'Checking for updates...'
$form.Controls.Add($lastChecked)

function New-Button($text, $x, $y, $w, $primary) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text
    $b.SetBounds($x, $y, $w, 32)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderColor = $cBorder
    if ($primary) { $b.BackColor = $cAccent; $b.ForeColor = [Drawing.Color]::White; $b.Font = $fontBold; $b.FlatAppearance.BorderColor = $cAccent }
    else { $b.BackColor = $cPanel; $b.ForeColor = $cText }
    $b.Cursor = 'Hand'
    return $b
}

$btnCheck    = New-Button 'Check again' 480 72 110 $false
$btnSettings = New-Button 'Settings'    600 72 100 $false
$form.Controls.Add($btnCheck)
$form.Controls.Add($btnSettings)

$list = New-Object Windows.Forms.ListView
$list.View = 'Details'
$list.FullRowSelect = $true
$list.MultiSelect = $false
$list.HeaderStyle = 'Nonclickable'
$list.BackColor = $cPanel
$list.ForeColor = $cText
$list.BorderStyle = 'FixedSingle'
$list.SetBounds(20, 112, 680, 220)
[void]$list.Columns.Add('Addon', 190)
[void]$list.Columns.Add('Game', 120)
[void]$list.Columns.Add('Installed', 100)
[void]$list.Columns.Add('Latest', 100)
[void]$list.Columns.Add('Status', 166)
# Dark column headers (Windows draws them light grey otherwise).
$headBrush = New-Object Drawing.SolidBrush($cHeader)
$list.OwnerDraw = $true
$list.Add_DrawColumnHeader({
    param($s, $e)
    $e.Graphics.FillRectangle($headBrush, $e.Bounds)
    $r = New-Object Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, ($e.Bounds.Width - 6), $e.Bounds.Height)
    [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $fontBold, $r, $cMuted,
        ([Windows.Forms.TextFormatFlags]::Left -bor [Windows.Forms.TextFormatFlags]::VerticalCenter))
})
$list.Add_DrawItem({ param($s, $e) $e.DrawDefault = $true })
$list.Add_DrawSubItem({ param($s, $e) $e.DrawDefault = $true })
$form.Controls.Add($list)

$notesLabel = New-Object Windows.Forms.Label
$notesLabel.Text = "What's new (click an addon above)"
$notesLabel.ForeColor = $cHeading
$notesLabel.Font = $fontBold
$notesLabel.SetBounds(20, 342, 400, 22)
$form.Controls.Add($notesLabel)

$notes = New-Object Windows.Forms.TextBox
$notes.Multiline = $true
$notes.ReadOnly = $true
$notes.ScrollBars = 'Vertical'
$notes.BackColor = $cPanel
$notes.ForeColor = $cText
$notes.BorderStyle = 'FixedSingle'
$notes.SetBounds(20, 366, 680, 90)
$form.Controls.Add($notes)

$status = New-Object Windows.Forms.Label
$status.ForeColor = $cMuted
$status.SetBounds(20, 474, 480, 32)
$status.Text = 'Close WoW before updating.'
$form.Controls.Add($status)

$btnUpdate = New-Button 'Update all' 540 470 160 $true
$form.Controls.Add($btnUpdate)

$script:cfg = Get-Config
$script:manifest = $null
$script:pending = @()

function Set-Status($text, $color) {
    $status.Text = $text
    if ($color) { $status.ForeColor = $color } else { $status.ForeColor = $cMuted }
    [Windows.Forms.Application]::DoEvents()
}

function Select-ClientFolder($client) {
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pick the $($ClientInfo[$client]) game folder (the one named _$($client)_ inside World of Warcraft)."
    if ($script:cfg.$client) { $dlg.SelectedPath = $script:cfg.$client }
    if ($dlg.ShowDialog($form) -eq 'OK') {
        $p = $dlg.SelectedPath
        if ((Split-Path $p -Leaf) -eq 'AddOns') { $p = Split-Path (Split-Path $p -Parent) -Parent }
        return $p
    }
    return $null
}

function Show-Settings {
    $dlg = New-Object Windows.Forms.Form
    $dlg.Text = 'Settings'
    $dlg.ClientSize = New-Object Drawing.Size(600, 230)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.BackColor = $cBack; $dlg.ForeColor = $cText; $dlg.Font = $font
    $y = 20
    $script:setBoxes = @{}
    foreach ($client in $ClientInfo.Keys) {
        $lbl = New-Object Windows.Forms.Label
        $lbl.Text = "$($ClientInfo[$client]) folder"
        $lbl.ForeColor = $cHeading
        $lbl.SetBounds(20, $y, 300, 22)
        $dlg.Controls.Add($lbl)
        $tb = New-Object Windows.Forms.TextBox
        $tb.SetBounds(20, ($y + 24), 450, 26)
        $tb.BackColor = $cPanel; $tb.ForeColor = $cText
        $tb.Text = [string]$script:cfg.$client
        $dlg.Controls.Add($tb)
        $script:setBoxes[$client] = $tb
        $br = New-Button 'Browse' 480 ($y + 22) 100 $false
        $br.Tag = $client
        $br.Add_Click({
            $c = $this.Tag
            $p = Select-ClientFolder $c
            if ($p) { $script:setBoxes[$c].Text = $p }
        })
        $dlg.Controls.Add($br)
        $y += 70
    }
    $hint = New-Object Windows.Forms.Label
    $hint.Text = 'Leave a folder empty to skip that game.'
    $hint.ForeColor = $cMuted
    $hint.SetBounds(20, ($y), 300, 22)
    $dlg.Controls.Add($hint)
    $ok = New-Button 'Save' 480 ($y - 4) 100 $true
    $ok.Add_Click({ $f = $this.FindForm(); $f.DialogResult = 'OK'; $f.Close() })
    $dlg.Controls.Add($ok)
    if ($dlg.ShowDialog($form) -eq 'OK') {
        foreach ($client in $ClientInfo.Keys) {
            $script:cfg | Add-Member -NotePropertyName $client -NotePropertyValue $script:setBoxes[$client].Text.Trim() -Force
        }
        Save-Config $script:cfg
        Update-List
    }
}

function Update-List {
    $list.Items.Clear()
    $notes.Text = ''
    $script:pending = @()
    $btnUpdate.Enabled = $false
    $lastChecked.Text = 'Checking for updates...'
    [Windows.Forms.Application]::DoEvents()
    try {
        $script:manifest = Get-Manifest
    } catch {
        $lastChecked.Text = 'Could not reach GitHub.'
        Set-Status "Check your internet connection, then click Check again. ($($_.Exception.Message))" $cOrange
        return
    }

    foreach ($client in $ClientInfo.Keys) {
        $dir = Get-AddOnsDir $script:cfg $client
        foreach ($a in $script:manifest.addons) {
            if (@($a.clients) -notcontains $client) { continue }
            $item = New-Object Windows.Forms.ListViewItem($a.name)
            [void]$item.SubItems.Add($ClientInfo[$client])
            if (-not $dir) {
                [void]$item.SubItems.Add('-')
                [void]$item.SubItems.Add([string]$a.version)
                [void]$item.SubItems.Add('Folder not set')
                $item.ForeColor = $cGrey
            } else {
                $inst = Get-InstalledVersion $dir $a.folders[0]
                $shown = $inst; if (-not $shown) { $shown = 'Not installed' }
                [void]$item.SubItems.Add([string]$shown)
                [void]$item.SubItems.Add([string]$a.version)
                if (Test-Newer $a.version $inst) {
                    $label = 'Update ready'; if (-not $inst) { $label = 'New, will install' }
                    [void]$item.SubItems.Add($label)
                    $item.ForeColor = $cOrange
                    $script:pending += [pscustomobject]@{ addon = $a; dir = $dir; client = $client; item = $item }
                } else {
                    [void]$item.SubItems.Add('Up to date')
                    $item.ForeColor = $cGreen
                }
            }
            $item.Tag = $a
            [void]$list.Items.Add($item)
        }
    }

    $lastChecked.Text = 'Last checked: ' + (Get-Date).ToString('MMM d, h:mm tt')
    $n = $script:pending.Count
    if ($n -gt 0) {
        $btnUpdate.Text = "Update all ($n)"
        $btnUpdate.Enabled = $true
        Set-Status 'Close WoW before updating.'
    } else {
        $btnUpdate.Text = 'Update all'
        Set-Status 'Everything is up to date.' $cGreen
    }
    Test-UpdaterUpdate
}

function Test-UpdaterUpdate {
    $u = $script:manifest.updater
    if (-not $u) { return }
    if (-not (Test-Newer $u.version $UpdaterVersion)) { return }
    $ans = [Windows.Forms.MessageBox]::Show($form,
        "A new version of the Addon Updater itself is ready (v$($u.version)). Update it now? It will reopen by itself.",
        'Addon Updater', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return }
    try {
        if (-not (Test-Path $TempDir)) { New-Item -ItemType Directory -Path $TempDir | Out-Null }
        $tmp = Join-Path $TempDir 'AddonUpdater.new.ps1'
        Get-RemoteFile $u.file $tmp
        if (-not (Test-Path $AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force | Out-Null }
        [IO.File]::Copy($tmp, $AppScript, $true)
        Start-Self
        $form.Close()
    } catch {
        Set-Status "Couldn't update the updater: $($_.Exception.Message)" $cOrange
    }
}

$btnUpdate.Add_Click({
    if (Test-WowRunning) {
        $ans = [Windows.Forms.MessageBox]::Show($form,
            "WoW looks like it's still open. Close it first, then click OK. (Click Cancel to stop.)",
            'Close WoW first', 'OKCancel', 'Warning')
        if ($ans -ne 'OK') { return }
        if (Test-WowRunning) { Set-Status 'WoW is still open. Close it, then try again.' $cOrange; return }
    }
    $btnUpdate.Enabled = $false; $btnCheck.Enabled = $false; $btnSettings.Enabled = $false
    $done = @(); $failed = @()
    foreach ($p in $script:pending) {
        Set-Status "Updating $($p.addon.name) for $($ClientInfo[$p.client])..."
        $p.item.SubItems[4].Text = 'Updating...'
        [Windows.Forms.Application]::DoEvents()
        try {
            Install-Addon $p.addon $p.dir
            $p.item.SubItems[2].Text = [string]$p.addon.version
            $p.item.SubItems[4].Text = 'Updated'
            $p.item.ForeColor = $cGreen
            $done += "$($p.addon.name) v$($p.addon.version) ($($ClientInfo[$p.client]))"
        } catch {
            $msg = $_.Exception.Message
            if ($msg -match 'denied') { $msg = 'Windows blocked the change. Right-click the shortcut and choose Run as administrator.' }
            $p.item.SubItems[4].Text = 'Failed'
            $p.item.ForeColor = [Drawing.Color]::FromArgb(240, 90, 80)
            $failed += "$($p.addon.name): $msg"
        }
        [Windows.Forms.Application]::DoEvents()
    }
    $script:pending = @()
    $btnCheck.Enabled = $true; $btnSettings.Enabled = $true
    $btnUpdate.Text = 'Update all'
    if ($failed.Count -gt 0) {
        Set-Status ("{0} updated, {1} failed. Details are in the pop-up." -f $done.Count, $failed.Count) $cOrange
        [Windows.Forms.MessageBox]::Show($form, ($failed -join "`r`n"), 'Some updates failed', 'OK', 'Warning') | Out-Null
    } else {
        Set-Status 'All done. Start WoW and your addons are current.' $cGreen
        [Windows.Forms.MessageBox]::Show($form, "Updated:`r`n" + ($done -join "`r`n"), 'Addon Updater', 'OK', 'Information') | Out-Null
    }
})

$list.Add_SelectedIndexChanged({
    if ($list.SelectedItems.Count -eq 0) { return }
    $a = $list.SelectedItems[0].Tag
    $text = "$($a.name) v$($a.version)"
    if ($a.date) { $text += "  ($($a.date))" }
    $text += "`r`n"
    if ($a.notes) { $text += [string]($a.notes -join "`r`n") } else { $text += 'No notes for this version.' }
    $notes.Text = $text
})

$btnCheck.Add_Click({ Update-List })
$btnSettings.Add_Click({ Show-Settings })

$form.Add_Shown({
    try { Repair-Launchers } catch { }
    $changed = $false
    foreach ($client in $ClientInfo.Keys) {
        if (-not $script:cfg.$client -or -not (Test-Path $script:cfg.$client)) {
            $found = Find-ClientFolder $client
            if ($found) { $script:cfg | Add-Member -NotePropertyName $client -NotePropertyValue $found -Force; $changed = $true }
        }
    }
    if (-not $script:cfg.firstRunDone) {
        $ans = [Windows.Forms.MessageBox]::Show($form,
            "Welcome! Found these game folders:`r`n`r`nWoW Forever: $(if ($script:cfg.forever) { $script:cfg.forever } else { 'not found' })`r`nRetail: $(if ($script:cfg.retail) { $script:cfg.retail } else { 'not found' })`r`n`r`nYou can change them any time under Settings.`r`n`r`nPut an Addon Updater shortcut on your desktop?",
            'Addon Updater', 'YesNo', 'Question')
        if ($ans -eq 'Yes') { try { New-DesktopShortcut } catch { } }
        $script:cfg | Add-Member -NotePropertyName firstRunDone -NotePropertyValue $true -Force
        $changed = $true
    }
    if ($changed) { Save-Config $script:cfg }
    Update-List
})

[void]$form.ShowDialog()
