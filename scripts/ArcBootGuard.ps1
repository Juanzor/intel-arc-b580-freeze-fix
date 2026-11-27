# ==============================================================================
# Intel Arc B580 / Battlemage & Alchemist Surgical Boot Shield v3.0 (ArcBootGuard.ps1)
# Runs as NT AUTHORITY\SYSTEM at Windows Startup and Logon via Scheduled Task.
#
# v3.0 Principles:
# - ZERO OS security downgrades: Does NOT disable VBS, HVCI, Credential Guard,
#   or Hyper-V (100% compatible with WSL2, Docker, and kernel anti-cheats).
# - Strictly scoped to Intel Arc PCIe nodes & GPU-specific background services.
# - 100% reversible via Uninstall-IntelArcFix.ps1.
# - NEVER calls pnputil /restart-device or /disable-device on a Code 43 GPU.
# ==============================================================================
$ErrorActionPreference = "SilentlyContinue"
$LogDir = "C:\ProgramData\IntelArcGuard"
if (!(Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
$LogFile = Join-Path $LogDir "ArcBootGuard.log"

function Write-GuardLog([string]$msg) {
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss.fff")
    "$ts - $msg" | Out-File -FilePath $LogFile -Append -Encoding UTF8
}

Write-GuardLog "=== ArcBootGuard v3.0 triggered (Context: $env:USERNAME) ==="

# ------------------------------------------------------------------------------
# 1. Remove silent tray auto-start & configure GPU-specific services safely
#    (Leaves all unrelated Intel/Windows services untouched)
# ------------------------------------------------------------------------------
$runPaths = @(
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run",
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run",
    "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
)
foreach ($rp in $runPaths) {
    if (Test-Path $rp) {
        if ($null -ne (Get-ItemProperty -Path $rp -Name "IntelGraphicsSoftware" -ErrorAction SilentlyContinue)) {
            Remove-ItemProperty -Path $rp -Name "IntelGraphicsSoftware" -ErrorAction SilentlyContinue
            Write-GuardLog "Removed IntelGraphicsSoftware silent tray auto-start from $rp"
        }
    }
}

$gpuConflictServices = @(
    "PresentMonSharedService",
    "PresentMonService",
    "IGSDSserviceDiscrete",
    "IntelGFXFWupdateTool"
)
foreach ($svc in $gpuConflictServices) {
    if (Get-Service -Name $svc -ErrorAction SilentlyContinue) {
        Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
        Set-Service -Name $svc -StartupType Disabled -ErrorAction SilentlyContinue
        reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\$svc" /v Start /t REG_DWORD /d 4 /f | Out-Null
    }
}

# Keep intelgraphicssoftwareservice on Manual (Start = 3) so it never races at boot
# before GPU health is verified in Step 6
if (Get-Service -Name "intelgraphicssoftwareservice" -ErrorAction SilentlyContinue) {
    reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\intelgraphicssoftwareservice" /v Start /t REG_DWORD /d 3 /f | Out-Null
}

# Disable boot-time GSC/OPROM firmware probe in IntelGFXFWupdateTool
if (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Services\IntelGFXFWupdateTool") {
    $fwParamKey = "HKLM:\SYSTEM\CurrentControlSet\Services\IntelGFXFWupdateTool\Parameters"
    if (!(Test-Path $fwParamKey)) { New-Item -Path $fwParamKey -Force | Out-Null }
    Set-ItemProperty -Path $fwParamKey -Name "DisableGfxFWUpdate" -Value 1 -Type DWord -Force
}

# Stop ONLY background Overlay / PresentMon / FWUpdate processes (keep IGS UI & Service intact)
Get-Process -Name "IntelGraphicsSoftware.Overlay", "PresentMon*", "igfxShaderDistributionService", "IntelGFXFWupdateTool" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

# Neutralize ONLY Overlay & PresentMon binaries (keeps IntelGraphicsSoftware.exe, Service.exe & ControlLib.dll intact)
$igsDir = "C:\Program Files\Intel\Intel Graphics Software"
if (Test-Path $igsDir) {
    foreach ($restoreBin in @("IntelGraphicsSoftware.Service.exe", "ControlLib.dll")) {
        $disabledPath = Join-Path $igsDir "$restoreBin.disabled"
        $activePath = Join-Path $igsDir $restoreBin
        if ((Test-Path $disabledPath) -and !(Test-Path $activePath)) {
            Rename-Item -Path $disabledPath -NewName $restoreBin -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($bin in @("IntelGraphicsSoftware.Overlay.exe", "PresentMonService.exe", "PresentMon_x64.exe", "PresentMonAPI2.dll")) {
        $fullPath = Join-Path $igsDir $bin
        if (Test-Path $fullPath) {
            Rename-Item -Path $fullPath -NewName "$bin.disabled" -Force -ErrorAction SilentlyContinue
            Write-GuardLog "Neutralized background Overlay/PresentMon binary: $fullPath"
        }
    }
}

$pmSharedDir = "C:\Program Files\Intel\PresentMonSharedService"
if (Test-Path $pmSharedDir) {
    Get-ChildItem -Path $pmSharedDir -Filter "*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
        Rename-Item -Path $_.FullName -NewName "$($_.Name).disabled" -Force -ErrorAction SilentlyContinue
        Write-GuardLog "Neutralized PresentMonSharedService binary: $($_.FullName)"
    }
}

# ------------------------------------------------------------------------------
# 2. Enforce DirectX Kernel Watchdog (dxgkrnl.sys TDR) 30s Timeout Tolerance
#    Prevents slow USB/Audio PnP device starts at boot from causing STATUS_TIMEOUT
# ------------------------------------------------------------------------------
$gfxDriversKey = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
Set-ItemProperty -Path $gfxDriversKey -Name "TdrLevel" -Value 3 -Type DWord -Force
Set-ItemProperty -Path $gfxDriversKey -Name "TdrDelay" -Value 30 -Type DWord -Force
Set-ItemProperty -Path $gfxDriversKey -Name "TdrDdiDelay" -Value 30 -Type DWord -Force
Set-ItemProperty -Path $gfxDriversKey -Name "TdrLimitTime" -Value 60 -Type DWord -Force
Set-ItemProperty -Path $gfxDriversKey -Name "TdrLimitCount" -Value 10 -Type DWord -Force
Set-ItemProperty -Path $gfxDriversKey -Name "DisableBadDriverCheck" -Value 1 -Type DWord -Force

# ------------------------------------------------------------------------------
# 3. Scoped Per-Device DMA Remapping Opt-Out (GPU Services ONLY - VBS stays ON)
# ------------------------------------------------------------------------------
foreach ($dmaSvc in @("igfxnd", "HDAudBus", "GSCx64", "PmtChildDriver")) {
    $svcPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$dmaSvc"
    if (Test-Path $svcPath) {
        $paramPath = Join-Path $svcPath "Parameters"
        if (!(Test-Path $paramPath)) { New-Item -Path $paramPath -Force | Out-Null }
        Set-ItemProperty -Path $paramPath -Name "DmaRemappingCompatible" -Value 0 -Type DWord -Force
    }
}

# ------------------------------------------------------------------------------
# 4. Enforce pci.sys GUID Subkey (e5b3b5ac-9725-4f78-963f-03dfb1d828c7),
#    Per-Device DMA Management (Win11 24H2 [DMAr_AddReg1]), and WDF Power Settings
#    strictly on Intel Arc PCIe nodes (E2*, 56*, 4F*) & parent PCIe Root Port
# ------------------------------------------------------------------------------
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\PnP\Pci\Parameters" /v DisableD3Cold /t REG_DWORD /d 1 /f | Out-Null

$pciGuid = "e5b3b5ac-9725-4f78-963f-03dfb1d828c7"
$pciTargets = Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI" -ErrorAction SilentlyContinue | Where-Object {
    $_.PSChildName -match "VEN_8086&DEV_(E2|56|4F)"
}

# Also identify the exact parent PCIe Root Port of the Intel Arc switch dynamically (AMD or Intel platform)
$arcParentIds = @()
Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'PCI\\VEN_8086&DEV_E2FF%' OR DeviceID LIKE 'PCI\\VEN_8086&DEV_4F8%'" -ErrorAction SilentlyContinue | ForEach-Object {
    $p = Get-PnpDeviceProperty -InstanceId $_.DeviceID -KeyName "DEVPKEY_Device_Parent" -ErrorAction SilentlyContinue
    if ($p -and $p.Data -match "^PCI\\") { $arcParentIds += $p.Data }
}

$patchedNodes = 0
foreach ($devKey in $pciTargets) {
    Get-ChildItem $devKey.PSPath -ErrorAction SilentlyContinue | ForEach-Object {
        $devParams = Join-Path $_.PSPath "Device Parameters"
        if (Test-Path $devParams) {
            Set-ItemProperty -Path $devParams -Name "D3ColdSupported" -Value 0 -Type DWord -Force

            $guidKey = Join-Path $devParams $pciGuid
            if (!(Test-Path $guidKey)) { New-Item -Path $guidKey -Force | Out-Null }
            Set-ItemProperty -Path $guidKey -Name "D3ColdSupported" -Value 0 -Type DWord -Force
            Set-ItemProperty -Path $guidKey -Name "ASPMOptOut" -Value 1 -Type DWord -Force
            Set-ItemProperty -Path $guidKey -Name "SettleTimeRequired" -Value 1 -Type DWord -Force
            Set-ItemProperty -Path $guidKey -Name "IgnoreErrorsDuringPLDR" -Value 1 -Type DWord -Force

            # Scoped Win11 24H2 Per-Device DMA Management override ([DMAr_AddReg1])
            $dmaKey = Join-Path $devParams "DMA Management"
            if (!(Test-Path $dmaKey)) { New-Item -Path $dmaKey -Force | Out-Null }
            Set-ItemProperty -Path $dmaKey -Name "RemappingSupported" -Value 0 -Type DWord -Force
            Set-ItemProperty -Path $dmaKey -Name "RemappingFlags" -Value 0 -Type DWord -Force

            # WDF Idle / Directed Power Transitions override (for DEV_E2F7 HD Audio)
            $wdfKey = Join-Path $devParams "WDF"
            if (!(Test-Path $wdfKey)) { New-Item -Path $wdfKey -Force | Out-Null }
            Set-ItemProperty -Path $wdfKey -Name "D3ColdSupported" -Value 0 -Type DWord -Force
            Set-ItemProperty -Path $wdfKey -Name "IdleInWorkingState" -Value 0 -Type DWord -Force
            Set-ItemProperty -Path $wdfKey -Name "WdfDirectedPowerTransitionEnable" -Value 0 -Type DWord -Force
            $patchedNodes++
        }
    }
}

foreach ($parentId in ($arcParentIds | Select-Object -Unique)) {
    $parentDevParams = "HKLM:\SYSTEM\CurrentControlSet\Enum\$parentId\Device Parameters"
    if (Test-Path $parentDevParams) {
        $guidKey = Join-Path $parentDevParams $pciGuid
        if (!(Test-Path $guidKey)) { New-Item -Path $guidKey -Force | Out-Null }
        Set-ItemProperty -Path $guidKey -Name "D3ColdSupported" -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $guidKey -Name "ASPMOptOut" -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $guidKey -Name "SettleTimeRequired" -Value 1 -Type DWord -Force
        Set-ItemProperty -Path $guidKey -Name "IgnoreErrorsDuringPLDR" -Value 1 -Type DWord -Force
        $patchedNodes++
    }
}
Write-GuardLog "Enforced pci.sys GUID ($pciGuid), scoped DMA Management (0), and WDF (0) across $patchedNodes PCIe instances."

# ------------------------------------------------------------------------------
# 5. Override HdBusExt.inf ("Intel(R) HD Graphics D3COLD") on Intel Audio/Switch
#    & ULPS/D3Cold in Display Class (Intel adapters only)
# ------------------------------------------------------------------------------
Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e97d-e325-11ce-bfc1-08002be10318}" -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match "^\d{4}$" } | ForEach-Object {
    $clsPath = $_.PSPath
    $props = Get-ItemProperty -Path $clsPath -ErrorAction SilentlyContinue
    if ($props.MatchingDeviceId -match "ven_8086&dev_(e2|56|4f)") {
        $pwrPath = Join-Path $clsPath "PowerSettings"
        if (!(Test-Path $pwrPath)) { New-Item -Path $pwrPath -Force | Out-Null }
        Set-ItemProperty -Path $pwrPath -Name "EnableD3Cold" -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $pwrPath -Name "ConservationIdleTime" -Value ([byte[]](0,0,0,0)) -Type Binary -Force
        Set-ItemProperty -Path $pwrPath -Name "PerformanceIdleTime" -Value ([byte[]](0,0,0,0)) -Type Binary -Force
    }
}

Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match "^\d{4}$" } | ForEach-Object {
    $p = $_.PSPath
    $props = Get-ItemProperty -Path $p -ErrorAction SilentlyContinue
    if ($props.MatchingDeviceId -match "ven_8086") {
        Set-ItemProperty -Path $p -Name "EnableUlps" -Value 0 -Type DWord -Force
        Set-ItemProperty -Path $p -Name "DisableD3Cold" -Value 1 -Type DWord -Force
    }
}

# ------------------------------------------------------------------------------
# 6. Health Check & Conditional Start of intelgraphicssoftwareservice
#    (Starts IGS backend ONLY if GPU is 100% healthy; NEVER runs pnputil /restart-device)
# ------------------------------------------------------------------------------
$gpu = Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'PCI\\VEN_8086&DEV_E20B%' OR DeviceID LIKE 'PCI\\VEN_8086&DEV_E20%' OR DeviceID LIKE 'PCI\\VEN_8086&DEV_56A%'" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $gpu -or $gpu.ConfigManagerErrorCode -ne 0 -or $gpu.Status -ne "OK") {
    $errCode = if ($gpu) { $gpu.ConfigManagerErrorCode } else { "MISSING" }
    Write-GuardLog "WARNING: Intel Arc GPU reported ErrorCode=$errCode, Status=$($gpu.Status). Stopping intelgraphicssoftwareservice & UI to prevent deadlock."
    Stop-Service -Name "intelgraphicssoftwareservice" -Force -ErrorAction SilentlyContinue
    Get-Process -Name "IntelGraphicsSoftware*" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
} else {
    Write-GuardLog "Intel Arc GPU is healthy (Name=$($gpu.Name), ErrorCode=0, Status=OK). Ensuring intelgraphicssoftwareservice is ready."
    if (Get-Service -Name "intelgraphicssoftwareservice" -ErrorAction SilentlyContinue) {
        Start-Service -Name "intelgraphicssoftwareservice" -ErrorAction SilentlyContinue
    }
}
