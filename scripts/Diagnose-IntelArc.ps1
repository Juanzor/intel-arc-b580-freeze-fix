# ==============================================================================
# Diagnose-IntelArc.ps1 (v3.0)
# Read-only diagnostic tool to audit Intel Arc B580 / B570 / Alchemist PCIe,
# Windows 11 24H2 DMA Management, pci.sys GUID D3Cold, TDR, and IGS status.
# ==============================================================================
$ErrorActionPreference = "SilentlyContinue"

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  INTEL ARC B580 / BATTLEMAGE STARTUP FREEZE DIAGNOSTIC v3.0" -ForegroundColor Cyan
Write-Host "==================================================================" -ForegroundColor Cyan

# 1. GPU Status
$gpu = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match "Intel|Arc|Basic" }
Write-Host "`n[1] Display Adapter Status:" -ForegroundColor Yellow
foreach ($g in $gpu) {
    Write-Host "  Name          : $($g.Name)"
    Write-Host "  DriverVersion : $($g.DriverVersion)"
    Write-Host "  Status / Code : $($g.Status) (ErrorCode: $($g.ConfigManagerErrorCode))"
    Write-Host "  Video Mode    : $($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution) @ $($g.CurrentRefreshRate)Hz"
}

# 2. Surgical Stage 1 Check (Fast Startup, PCIe GUID D3Cold/ASPM, Scoped DMA, TDR)
Write-Host "`n[2] Stage 1 Surgical PCIe/Power Check (Zero OS Security Downgrades):" -ForegroundColor Yellow
$pwr  = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"
$dg   = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"
$igfx = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\igfxnd\Parameters"
$gfx  = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"

Write-Host "  Fast Startup (HiberbootEnabled)         : $(if ($pwr.HiberbootEnabled -eq 0) { 'SAFE (0 - Disabled)' } else { "VULNERABLE ($($pwr.HiberbootEnabled))" })"
Write-Host "  igfxnd Service DmaRemappingCompatible   : $(if ($igfx.DmaRemappingCompatible -eq 0) { 'SAFE (0)' } else { "VULNERABLE ($($igfx.DmaRemappingCompatible))" })"
Write-Host "  dxgkrnl TDR Timeout (TdrDelay/DdiDelay) : $(if ($gfx.TdrDelay -ge 20) { "SAFE ($($gfx.TdrDelay)s)" } else { "VULNERABLE ($($gfx.TdrDelay)s)" })"
Write-Host "  OS VBS Status (Informational Only)      : $($dg.EnableVirtualizationBasedSecurity) (v3.0 does NOT require disabling VBS)"

$pciGuid = "e5b3b5ac-9725-4f78-963f-03dfb1d828c7"
Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI" | Where-Object { $_.PSChildName -match "VEN_8086&DEV_E2" } | ForEach-Object {
    $devId = $_.PSChildName
    Get-ChildItem $_.PSPath | ForEach-Object {
        $dp = Join-Path $_.PSPath "Device Parameters"
        $g = Get-ItemProperty (Join-Path $dp $pciGuid)
        $d = Get-ItemProperty (Join-Path $dp "DMA Management")
        Write-Host "  $devId -> pci.sys GUID [D3Cold=$($g.D3ColdSupported), ASPMOptOut=$($g.ASPMOptOut)] | Win11 24H2 DMA [RemappingSupported=$($d.RemappingSupported)]"
    }
}

# 3. Stage 2 Check (Conditional IGS Service & Neutralized PresentMon/Overlay)
Write-Host "`n[3] Stage 2 Protection Check (Post-Login Deadlock Prevention):" -ForegroundColor Yellow
foreach ($svcName in @("intelgraphicssoftwareservice", "PresentMonSharedService", "IntelGFXFWupdateTool", "IGSDSserviceDiscrete")) {
    $s = Get-CimInstance Win32_Service -Filter "Name='$svcName'"
    Write-Host "  Service $svcName : $(if ($s) { "$($s.State) ($($s.StartMode))" } else { 'SAFE (Not installed)' })"
}

# 4. Historical Kernel-PnP Event ID 1011 Check
Write-Host "`n[4] Historical Kernel-PnP Event ID 1011 (Surprise Removal):" -ForegroundColor Yellow
$events1011 = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Kernel-PnP/Device Management'; Id=1011} -MaxEvents 10 -ErrorAction SilentlyContinue
if ($events1011) {
    foreach ($ev in $events1011) {
        Write-Host "    - $($ev.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss.fff')) : $($ev.Message -replace '\r?\n', ' ')" -ForegroundColor Red
    }
} else {
    Write-Host "  0 recent Event ID 1011 occurrences found." -ForegroundColor Green
}
Write-Host "==================================================================" -ForegroundColor Cyan
