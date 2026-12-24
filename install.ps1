<#
.SYNOPSIS
    Installs the latest Microsoft Store, winget (App Installer), Windows Terminal
    and PowerShell 7 on Windows 10/11 - including LTSC / IoT Enterprise LTSC,
    which ship without them.

.USAGE
    irm https://raw.githubusercontent.com/ycinhdj/ltsc-essentials/main/install.ps1 | iex

    Safe to re-run: anything already installed is skipped or upgraded to latest.
#>

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference    = 'SilentlyContinue'   # makes Invoke-WebRequest much faster on 5.1
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $ScriptUrl = 'https://raw.githubusercontent.com/ycinhdj/ltsc-essentials/main/install.ps1'

    function Write-Step([string]$m) { Write-Host "`n==> $m" -ForegroundColor Cyan }
    function Write-Ok([string]$m)   { Write-Host "    $m" -ForegroundColor Green }
    function Write-Note([string]$m) { Write-Host "    $m" -ForegroundColor Yellow }

    # ---------------------------------------------------------------- elevation
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)

    # ------------------------------------------------------- remote (SSH) run
    # Windows refuses to install app packages (Store, winget) from an SSH logon
    # (0x80070005, access denied), and UAC can't be answered over SSH. So when
    # run over SSH, re-run this script inside the same user's signed-in desktop
    # session through a one-shot scheduled task, and stream its output back.
    if ($env:SSH_CONNECTION -or $env:SSH_CLIENT) {
        Write-Host 'SSH session detected: re-running inside your signed-in desktop session...' -ForegroundColor Cyan
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name   # $env:USERDOMAIN is wrong over SSH
        $signedIn = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | ForEach-Object {
            $o = Invoke-CimMethod -InputObject $_ -MethodName GetOwner
            "$($o.Domain)\$($o.User)"
        }
        if ($signedIn -notcontains $me) {
            throw "Over SSH, $me must also be signed in on the PC's screen (Windows only installs apps in a desktop session). Sign in there, then re-run."
        }

        $work   = Join-Path $env:TEMP ('ltsc-essentials-remote-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        $self   = Join-Path $work 'install.ps1'
        $runner = Join-Path $work 'run.ps1'
        $log    = Join-Path $work 'log.txt'
        $done   = Join-Path $work 'done'
        if ($PSCommandPath) { Copy-Item $PSCommandPath $self }
        else { Invoke-WebRequest -UseBasicParsing $ScriptUrl -OutFile $self }
        Set-Content -Path $runner -Encoding UTF8 -Value (
            "try { & '$self' *>&1 | Out-File -FilePath '$log' -Append -Encoding utf8 -Width 300 } " +
            "finally { Set-Content -Path '$done' -Value done }")

        $task  = 'ltsc-essentials-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $level = if ($isAdmin) { 'Highest' } else { 'Limited' }   # non-admin: UAC shows on the PC's screen
        $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument (
            "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File `"$runner`"")
        $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel $level
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                        -ExecutionTimeLimit (New-TimeSpan -Hours 1)
        try {
            Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Settings $settings -Force | Out-Null
            Start-ScheduledTask -TaskName $task
            $started = Get-Date
            $shown   = 0
            while ($true) {
                $finished = Test-Path $done
                if (Test-Path $log) {
                    $lines = @(Get-Content -Path $log -Encoding UTF8)
                    if ($lines.Count -gt $shown) {
                        $lines[$shown..($lines.Count - 1)] | ForEach-Object { Write-Host $_ }
                        $shown = $lines.Count
                    }
                }
                if ($finished) { break }
                if (((Get-Date) - $started).TotalSeconds -gt 60 -and
                    (Get-ScheduledTask -TaskName $task).State -ne 'Running') {
                    throw 'The desktop-session task stopped without finishing. Run the script on the PC itself instead.'
                }
                Start-Sleep -Seconds 2
            }
        }
        finally {
            Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
            Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
        }
        return
    }

    if (-not $isAdmin) {
        Write-Host 'Requesting administrator rights (needed for PowerShell 7)...' -ForegroundColor Cyan
        if ($PSCommandPath) { $cmd = "& '$PSCommandPath'" } else { $cmd = "irm '$ScriptUrl' | iex" }
        try {
            Start-Process powershell.exe -Verb RunAs -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $cmd)
            Write-Host 'Continuing in the new administrator window.'
            return
        } catch {
            Write-Note 'Elevation declined - continuing without admin. PowerShell 7 may fail to install.'
        }
    }

    # ---------------------------------------------------------------- prechecks
    if ([Environment]::OSVersion.Version.Build -lt 17763) {
        throw 'Windows 10 1809 (build 17763) or newer is required.'
    }
    if ($PSVersionTable.PSEdition -eq 'Core') {
        Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue
    }

    $rawArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $arch = switch ($rawArch) { 'ARM64' { 'arm64' } 'x86' { 'x86' } default { 'x64' } }

    $tmp = Join-Path $env:TEMP ('ltsc-essentials-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    function Get-WingetPath {
        $p = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
        if (Test-Path $p) { return $p }
        $c = Get-Command winget.exe -ErrorAction SilentlyContinue
        if ($c) { return $c.Source }
        return $null
    }

    $results = [ordered]@{}

    try {
        # ------------------------------------------------------------ 1. Store
        Write-Step 'Microsoft Store'
        $store = Get-AppxPackage -Name Microsoft.WindowsStore
        if ($store) {
            Write-Ok "Already installed ($($store.Version))."
        } else {
            Write-Host '    Installing via wsreset -i (runs in the background, can take a few minutes)...'
            Start-Process wsreset.exe -ArgumentList '-i' -Wait
            $deadline = (Get-Date).AddMinutes(10)
            while (-not (Get-AppxPackage -Name Microsoft.WindowsStore) -and (Get-Date) -lt $deadline) {
                Start-Sleep -Seconds 5
            }
            $store = Get-AppxPackage -Name Microsoft.WindowsStore
            if ($store) { Write-Ok "Installed ($($store.Version))." }
            else { Write-Note 'Store did not appear within 10 minutes. Re-run later, or check Windows Update/connectivity.' }
        }
        # Ask the Store to update itself and all Store apps to latest (best effort).
        if ($store -and $isAdmin) {
            try {
                Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
                    Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop | Out-Null
                Write-Ok 'Triggered Store self-update scan.'
            } catch { }
        }
        $results['Microsoft Store'] = if ($store) { $store.Version } else { 'FAILED' }

        # ------------------------------------------------------------ 2. winget
        Write-Step 'winget (App Installer)'
        $winget  = Get-WingetPath
        $current = $null
        if ($winget) { try { $current = (& $winget --version).Trim() } catch { } }
        $latest = $null
        try {
            $latest = (Invoke-RestMethod -UseBasicParsing 'https://api.github.com/repos/microsoft/winget-cli/releases/latest').tag_name
        } catch { Write-Note 'Could not query latest winget version; installing anyway.' }

        if ($current -and $latest -and ($current -eq $latest)) {
            Write-Ok "Already latest ($current)."
        } else {
            if ($current) { Write-Host "    Upgrading $current -> $latest ..." } else { Write-Host "    Installing $latest ..." }
            $base   = 'https://github.com/microsoft/winget-cli/releases/latest/download'
            $bundle = Join-Path $tmp 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle'
            $zip    = Join-Path $tmp 'DesktopAppInstaller_Dependencies.zip'
            $depDir = Join-Path $tmp 'deps'
            Invoke-WebRequest -UseBasicParsing "$base/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle" -OutFile $bundle
            Invoke-WebRequest -UseBasicParsing "$base/DesktopAppInstaller_Dependencies.zip" -OutFile $zip
            Expand-Archive -Path $zip -DestinationPath $depDir -Force

            $deps = Get-ChildItem $depDir -Recurse -File -Include *.appx, *.msix |
                    Where-Object { $_.FullName -match "\\$arch\\" }
            foreach ($dep in $deps) {
                try {
                    Add-AppxPackage -Path $dep.FullName -ErrorAction Stop
                    Write-Ok "Dependency: $($dep.Name)"
                } catch {
                    # 0x80073D06 = a newer version is already installed -> fine
                    if ($_.Exception.Message -notmatch '0x80073D06') {
                        Write-Note "Dependency $($dep.Name): $($_.Exception.Message.Split("`n")[0])"
                    }
                }
            }
            Add-AppxPackage -Path $bundle -ForceApplicationShutdown -ErrorAction Stop

            # Make sure the winget.exe alias gets registered.
            $deadline = (Get-Date).AddSeconds(30)
            while (-not (Get-WingetPath) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 2 }
            if (-not (Get-WingetPath)) {
                Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe
                Start-Sleep -Seconds 5
            }
            $winget = Get-WingetPath
            if (-not $winget) { throw 'winget installed but winget.exe was not found. Sign out and back in, then re-run.' }
            $current = (& $winget --version).Trim()
            Write-Ok "Installed ($current)."
        }
        $results['winget'] = $current

        # Refresh sources once so the installs below don't stall on agreements.
        & $winget source update --disable-interactivity | Out-Null

        # ------------------------------------------------ 3 + 4. winget packages
        $packages = [ordered]@{
            'Microsoft.WindowsTerminal' = 'Windows Terminal'
            'Microsoft.PowerShell'      = 'PowerShell 7'
        }
        foreach ($id in $packages.Keys) {
            $name = $packages[$id]
            Write-Step $name
            # 'install' upgrades to latest if already present (exit code 0x8A15002B = nothing newer).
            & $winget install --id $id --exact --source winget --silent `
                --accept-source-agreements --accept-package-agreements --disable-interactivity
            & $winget list --id $id --exact --source winget --accept-source-agreements --disable-interactivity | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-Ok 'OK.'; $results[$name] = 'latest' }
            else { Write-Note "$name does not appear to be installed."; $results[$name] = 'FAILED' }
        }
    }
    finally {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    }

    # ---------------------------------------------------------------- summary
    Write-Step 'Summary'
    foreach ($k in $results.Keys) {
        $v = $results[$k]
        $color = if ($v -eq 'FAILED') { 'Red' } else { 'Green' }
        Write-Host ('    {0,-18} {1}' -f $k, $v) -ForegroundColor $color
    }
    Write-Host "`nDone. Open a NEW terminal window so 'winget' and 'pwsh' are on PATH." -ForegroundColor Cyan
    Write-Host "Tip: in Windows Terminal > Settings > Startup, set PowerShell 7 as the default profile." -ForegroundColor DarkGray
}
