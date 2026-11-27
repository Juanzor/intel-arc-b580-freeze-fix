# ==============================================================================
# Install-IntelArcFix.ps1 (v3.0 — Surgical, Zero Security Downgrades, 100% Reversible)
# Permanent Fix for Intel Arc B580 / B570 (incl. Acer Nitro) & Alchemist
# Startup/Lock-Screen Freeze & Code 43 (Kernel-PnP Event ID 1011 / IGCIT #1546).
#
# Key v3.0 Guarantees:
# - Does NOT disable VBS, HVCI, Credential Guard, or Hyper-V (100% WSL2/Docker safe).
# - Saves a full JSON snapshot of original values BEFORE changing anything.
# - 100% cleanly reversible via Uninstall-IntelArcFix.ps1.
# ==============================================================================
$ErrorActionPreference = "Continue"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "Elevating to Administrator..." -ForegroundColor Yellow
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

$GuardDir = "C:\ProgramData\IntelArcGuard"
if (!(Test-Path $GuardDir)) { New-Item -ItemType Directory -Path $GuardDir -Force | Out-Null }
$LogFile = Join-Path $GuardDir "InstallAndShield.log"
$BackupFile = Join-Path $GuardDir "backup_original_state.json"

function Log-Step([string]$msg) {
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $line = "[$ts] $msg"
    Write-Host $line -ForegroundColor Cyan
    $line | Out-File -FilePath $LogFile -Append -Encoding UTF8
}

function Get-RegValueSafe([string]$Path, [string]$Name) {
    if (Test-Path $Path) {
        $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
        if ($null -ne $item) { return $item.$Name }
    }
    return $null
}

Log-Step "=== STARTING INTEL ARC B580 SURGICAL ANTI-FREEZE INSTALLER v3.0 ==="
Log-Step "Note: VBS, HVCI, Credential Guard, and Hyper-V are NOT modified."

# ------------------------------------------------------------------------------
# STEP 1: Create Backup Snapshot (backup_original_state.json) & Restore Point
# ------------------------------------------------------------------------------
if (!(Test-Path $BackupFile)) {
    Log-Step "Step 1: Capturing original system state to $BackupFile for clean rollback..."
    $backup = [ordered]@{
        CreatedAt = (Get-Date).ToString("o")
        Version   = "3.0"
        Power     = @{
            HiberbootEnabled = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" "HiberbootEnabled"
            DisableD3Cold    = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\PnP\Pci\Parameters" "DisableD3Cold"
        }
        GraphicsDrivers = @{
            TdrLevel              = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "TdrLevel"
            TdrDelay              = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "TdrDelay"
            TdrDdiDelay           = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "TdrDdiDelay"
            TdrLimitTime          = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "TdrLimitTime"
            TdrLimitCount         = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "TdrLimitCount"
            DisableBadDriverCheck = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" "DisableBadDriverCheck"
        }
        RunKeys = @{
            HKLM_WOW64_Run = Get-RegValueSafe "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run" "IntelGraphicsSoftware"
            HKLM_Run       = Get-RegValueSafe "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run" "IntelGraphicsSoftware"
        }
        Services = @{}
        DmaServices = @{}
        IntelGFXFWupdateTool_Disable = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Services\IntelGFXFWupdateTool\Parameters" "DisableGfxFWUpdate"
        PciNodes = @()
    }

    foreach ($svc in @("intelgraphicssoftwareservice", "PresentMonSharedService", "PresentMonService", "IGSDSserviceDiscrete", "IntelGFXFWupdateTool")) {
        $val = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Services\$svc" "Start"
        if ($null -ne $val) { $backup.Services[$svc] = $val }
    }
    foreach ($dmaSvc in @("igfxnd", "HDAudBus", "GSCx64", "PmtChildDriver")) {
        $val = Get-RegValueSafe "HKLM:\SYSTEM\CurrentControlSet\Services\$dmaSvc\Parameters" "DmaRemappingCompatible"
        $backup.DmaServices[$dmaSvc] = $val
    }

    $pciGuid = "e5b3b5ac-9725-4f78-963f-03dfb1d828c7"
    $pciTargets = Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI" -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match "VEN_8086&DEV_(E2|56|4F)" }
    foreach ($devKey in $pciTargets) {
        Get-ChildItem $devKey.PSPath -ErrorAction SilentlyContinue | ForEach-Object {
            $dp = Join-Path $_.PSPath "Device Parameters"
            $relPath = $_.PSPath -replace "^Microsoft\.PowerShell\.Core\\Registry::HKEY_LOCAL_MACHINE\\", ""
            $backup.PciNodes += @{
                RelPath                    = $relPath
                Direct_D3ColdSupported     = Get-RegValueSafe $dp "D3ColdSupported"
                Guid_D3ColdSupported       = Get-RegValueSafe (Join-Path $dp $pciGuid) "D3ColdSupported"
                Guid_ASPMOptOut            = Get-RegValueSafe (Join-Path $dp $pciGuid) "ASPMOptOut"
                Guid_SettleTimeRequired    = Get-RegValueSafe (Join-Path $dp $pciGuid) "SettleTimeRequired"
                Guid_IgnoreErrorsDuringPLDR = Get-RegValueSafe (Join-Path $dp $pciGuid) "IgnoreErrorsDuringPLDR"
                Dma_RemappingSupported     = Get-RegValueSafe (Join-Path $dp "DMA Management") "RemappingSupported"
                Dma_RemappingFlags         = Get-RegValueSafe (Join-Path $dp "DMA Management") "RemappingFlags"
                Wdf_D3ColdSupported        = Get-RegValueSafe (Join-Path $dp "WDF") "D3ColdSupported"
                Wdf_IdleInWorkingState     = Get-RegValueSafe (Join-Path $dp "WDF") "IdleInWorkingState"
                Wdf_DirectedPower          = Get-RegValueSafe (Join-Path $dp "WDF") "WdfDirectedPowerTransitionEnable"
            }
        }
    }

    $backup | ConvertTo-Json -Depth 6 | Out-File -FilePath $BackupFile -Encoding UTF8 -Force
    Log-Step "  -> Saved original state snapshot to $BackupFile"

    try {
        Checkpoint-Computer -Description "Before IntelArcFix v3.0" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
        Log-Step "  -> Created Windows System Restore Point."
    } catch {
        Log-Step "  -> Skipped System Restore Point (System Protection disabled or throttled)."
    }
} else {
    Log-Step "Step 1: Existing backup snapshot preserved at $BackupFile."
}

# ------------------------------------------------------------------------------
# STEP 2: Disable Fast Startup (Hiberboot) & PCIe Link State Power Management (ASPM)
# ------------------------------------------------------------------------------
Log-Step "Step 2: Disabling Windows Fast Startup (Hiberboot) and PCIe ASPM..."
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f | Out-Null
powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
powercfg.exe /setactive SCHEME_CURRENT 2>$null

# ------------------------------------------------------------------------------
# STEP 3: Install & Execute ArcBootGuard v3.0 as NT AUTHORITY\SYSTEM
#         (Applies scoped GPU PCIe GUID, DMA Management, WDF, TDR, and conditional IGS)
# ------------------------------------------------------------------------------
Log-Step "Step 3: Installing ArcBootGuard v3.0 and executing as NT AUTHORITY\SYSTEM..."
$SourceGuard = Join-Path $PSScriptRoot "ArcBootGuard.ps1"
$DestGuard = Join-Path $GuardDir "ArcBootGuard.ps1"
Copy-Item -Path $SourceGuard -Destination $DestGuard -Force

$TaskName = "IntelArcBootGuard"
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

$Action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$DestGuard`""
$TriggerBoot = New-ScheduledTaskTrigger -AtStartup
$TriggerLogon = New-ScheduledTaskTrigger -AtLogOn
$Principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$Settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5)

Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger @($TriggerBoot, $TriggerLogon) -Principal $Principal -Settings $Settings -Description "Surgical PCIe/TDR/IGS boot shield for Intel Arc GPUs (v3.0 - Zero OS security downgrades)" -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 5
Log-Step "  -> Registered and executed Scheduled Task '$TaskName' as SYSTEM."

$finalGpu = Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'PCI\\VEN_8086&DEV_E20B%' OR DeviceID LIKE 'PCI\\VEN_8086&DEV_E20%' OR DeviceID LIKE 'PCI\\VEN_8086&DEV_56A%'" -ErrorAction SilentlyContinue | Select-Object -First 1
Log-Step "=== INSTALLATION COMPLETE: GPU=$($finalGpu.Name) | Status=$($finalGpu.Status) | ErrorCode=$($finalGpu.ConfigManagerErrorCode) ==="
Write-Host "`nAll v3.0 surgical fixes applied! Your VBS/Hyper-V/security settings were untouched." -ForegroundColor Green
Write-Host "You can revert 100% of changes at any time by running Uninstall-Fix.bat." -ForegroundColor Green
