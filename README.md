# Intel Arc B580 / B570 (Acer Nitro & Battlemage) — Startup / Lock-Screen Freeze & Code 43 (`Event ID 1011` / IGCIT #1546): Surgical Fix (v3.0)

[![Platform](https://img.shields.io/badge/OS-Windows%2011%2024H2%20%2F%2023H2%20%2F%2010-0078D6?logo=windows)](https://github.com/Juanzor/intel-arc-b580-freeze-fix)
[![GPU](https://img.shields.io/badge/GPU-Acer%20Nitro%20B580%20%7C%20B570%20%7C%20Arc%20A--Series-0068B5?logo=intel)](https://github.com/Juanzor/intel-arc-b580-freeze-fix)
[![Version](https://img.shields.io/badge/Release-v3.0%20Zero--VBS--Changes%20%26%20Full--Rollback-brightgreen)](https://github.com/Juanzor/intel-arc-b580-freeze-fix)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

> **Important Update (`v3.0` — Responding to [IGCIT #1546](https://github.com/IGCIT/Intel-GPU-Community-Issue-Tracker-IGCIT/issues/1546) & `r/IntelArc` Feedback):**
> Thank you to community reviewers (`Squall-Leonhart`, `binsi13`, `NappeFTV`, `straybinary`) on **IGCIT #1546** for auditing earlier versions! Based on both community feedback and controlled A/B logs from Nov 1 – Nov 27:
> 1. **v3.0 does NOT touch VBS, HVCI, Credential Guard, or Hyper-V (`bcdedit`).** Our own Nov 1 crash log proved that disabling VBS/Hyper-V did *not* prevent `Event ID 1011` (the GPU still dropped out while VBS was `policies: 0`), whereas the surgical GPU/PCIe fixes stopped the freeze completely. Leaving OS security intact keeps **WSL2, Docker, Windows Sandbox, and kernel anti-cheats 100% working**.
> 2. **v3.0 is 100% cleanly reversible (`Uninstall-Fix.bat`).** Before changing anything, `Install-IntelArcFix.ps1` saves an exact JSON snapshot (`C:\ProgramData\IntelArcGuard\backup_original_state.json`) + optional System Restore Point, and `Uninstall-IntelArcFix.ps1` runs a one-shot `NT AUTHORITY\SYSTEM` rollback to cleanly restore **every single key** (including `Enum\PCI`, `Control\Class`, TDR, Fast Startup, services, and binaries). *(Users migrating from older `v1.0`/`v2.x` can also run `.\scripts\Uninstall-IntelArcFix.ps1 -RestoreVBS` to re-enable VBS/Hyper-V).*
> 3. **Verified Stability:** Running cleanly on **Acer Nitro Intel Arc B580 OC (`PCI\VEN_8086&DEV_E20B&SUBSYS_18771025`)** on **Windows 11 24H2** for **26+ consecutive days (`2026-11-01` – `2026-11-27`) with `0` freezes**, including cleanly surviving an in-place driver upgrade from `32.0.101.9150` → **`32.0.101.9175`** without rolling back to `8826`.

---

## 1. Symptoms Checklist

- **Hardware:** Intel Arc B580 / B570 (heavily affecting **Acer Nitro** models such as `SUBSYS_18771025`, as tracked in [IGCIT #1546](https://github.com/IGCIT/Intel-GPU-Community-Issue-Tracker-IGCIT/issues/1546)) and Arc A-Series GPUs.
- **OS:** Windows 11 (24H2 / 26H2 / 23H2) or Windows 10.
- **The Cycle:**
  1. Updating to any driver newer than `32.0.101.8826` (`89xx`, `9030`, `9150`, `9175`, etc.) works initially, then freezes Windows solid on the lock screen or ~30–40 seconds after startup/wake.
  2. Every warm reboot keeps freezing until you boot into **Safe Mode** and run **DDU**.

---

## 2. Root Cause (Two-Stage Mechanism)

Captured via millisecond-level Windows Event Logs, `WATCHDOG-*.dmp` kernel dumps, and Intel DCH INF inspection (`iigd_dch_d.inf`, `memcntrl.inf`, `HdBusExt.inf`, `C:\Windows\INF\pci.inf`) — see [`docs/FORENSIC_TIMELINE_EN.md`](./docs/FORENSIC_TIMELINE_EN.md) for the full timeline:

1. **Stage 1 — Silent Boot Drop to `Code 43` (`Kernel-PnP Event ID 1011`):**
   - **Hidden `pci.sys` GUID Subkey (`e5b3b5ac-9725-4f78-963f-03dfb1d828c7`):** Both `iigd_dch_d.inf` (`DEV_E20B`) and `memcntrl.inf` (`DEV_E2FF`, `DEV_E2F0`, `DEV_E2F1`) include `Needs = PciD3ColdSupported.Hw` from `C:\Windows\INF\pci.inf`, which enables `D3ColdSupported = 1` inside the `SYSTEM`-owned `pci.sys` GUID subkey (`Device Parameters\e5b3b5ac-9725-4f78-963f-03dfb1d828c7`). Meanwhile, `HdBusExt.inf` enables `PowerSettings\EnableD3Cold = 1` and `WDF\IdleInWorkingState = 1` on the card's PCIe Audio controller (`DEV_E2F7`).
   - **Windows 11 24H2 (`wNext`) Per-Device DMA Remapping (`[DMAr_AddReg1]`):** On Windows 11 24H2 (`[BMG_IAG_E20B_FWU_WNEXT.HW]`), `iigd_dch_d.inf` sets `Device Parameters\DMA Management\RemappingSupported = 1` and `RemappingFlags = 1` per-device. Opting **only the Intel Arc PCIe device** out of DMA remapping avoids touching OS-wide VBS/Hyper-V.
   - **Boot Firmware Probe & PnP Contention (`STATUS_TIMEOUT`):** `IntelGFXFWupdateTool` probes GSC/OPROM firmware on every driver start (`DisableGfxFWUpdate = 0`), and slow USB/Audio PnP device starts (e.g., `MOTUCoreUAC` stalling PnP for `5,034 ms`, `Driver Watchdog Event ID 902/903`) push `dxgkrnl.sys` past its default `TdrDelay`, causing `Event ID 1011` (`Code 43`).
2. **Stage 2 — Post-Login / Lock-Screen Total Kernel Freeze:**
   - When `intelgraphicssoftwareservice` (`Auto`) or `HKLM\...\Run\IntelGraphicsSoftware` auto-launches `IntelGraphicsSoftware.exe` / `Overlay.exe` + `PresentMonAPI2.dll` against a GPU in `Code 43`, calling `ControlLib.dll` (`ctlInit()` / `ctlEnumerateDevices()`) deadlocks `igdkmdnd64.sys` and freezes Windows solid.
   - *(Note: Calling `pnputil /restart-device` on a `Code 43` Battlemage GPU also deadlocks `dxgkrnl.sys` inside `System` PID 4 — removed since v2.0).*

---

## 3. Exactly What v3.0 Changes (And What It Does NOT Touch)

### What v3.0 DOES (Strictly GPU/PCIe Scoped)
1. **Saves Full Pre-Install Snapshot:** Writes `C:\ProgramData\IntelArcGuard\backup_original_state.json` + attempts a Windows System Restore Point before touching any key.
2. **Disables Fast Startup (`HiberbootEnabled = 0`) & PCIe ASPM (`powercfg`):** Prevents stale PCIe switch power states across shutdowns.
3. **Applies `pci.sys` Power/Reset Stability Flags strictly on Intel Arc PCIe nodes (`E2FF`, `E2F0`, `E2F1`, `E20B`, `E2F7`) & its dynamically detected parent PCIe Root Port:**
   - `e5b3b5ac-9725-4f78-963f-03dfb1d828c7`: `D3ColdSupported = 0`, `ASPMOptOut = 1`, `SettleTimeRequired = 1`, `IgnoreErrorsDuringPLDR = 1`.
   - `DEV_E2F7` HD Audio: `PowerSettings\EnableD3Cold = 0`, `WDF\IdleInWorkingState = 0`, `WdfDirectedPowerTransitionEnable = 0`.
4. **Scoped Per-Device DMA Opt-Out (GPU Only):** Sets `Device Parameters\DMA Management\RemappingSupported = 0` & `RemappingFlags = 0` on `VEN_8086` Arc nodes only (leaving OS-level VBS/Hyper-V untouched).
5. **Increases `dxgkrnl.sys` TDR Tolerance to `30s` & Disables Boot Firmware Probe (`IntelGFXFWupdateTool` `DisableGfxFWUpdate = 1`).**
6. **Conditional `intelgraphicssoftwareservice` (`Manual`) & Neutralized `Overlay.exe` / `PresentMonAPI2.dll`:**
   - Removes silent tray auto-start from `Run`, disables `PresentMonSharedService` / `Overlay.exe` / `PresentMonAPI2.dll`, and sets `intelgraphicssoftwareservice` to **`Manual`** so `ArcBootGuard.ps1` starts it **only after confirming `ErrorCode == 0`** — keeping the **Intel Graphics Software** UI 100% functional whenever you open it manually.

### What v3.0 DOES NOT Touch
- **Does NOT disable VBS, HVCI (Memory Integrity), Credential Guard, or Hyper-V (`bcdedit`).**
- **Does NOT break WSL2, Docker, Windows Sandbox, or kernel anti-cheats.**
- **Does NOT touch unrelated Intel/Windows telemetry services** (`ESRV`, `SUR`, `DSA`, etc.).
- **Does NOT call `pnputil /restart-device` or `/disable-device`.**

---

## 4. 1-Click Install, Diagnose & 100% Clean Uninstall

- **Install:** Double-click **`Install-Fix.bat`** (or run `.\scripts\Install-IntelArcFix.ps1` as Administrator).
- **Audit (Read-Only):** Double-click **`Diagnose.bat`** (or run `.\scripts\Diagnose-IntelArc.ps1`).
- **100% Clean Uninstall / Rollback:** Double-click **`Uninstall-Fix.bat`** (or run `.\scripts\Uninstall-IntelArcFix.ps1` as Administrator).
  - *Migrating/uninstalling from older `v1.0`/`v2.x`?* Run `.\scripts\Uninstall-IntelArcFix.ps1 -RestoreVBS` to also re-enable VBS, Credential Guard, and Hyper-V (`bcdedit /set hypervisorlaunchtype auto`).

---

## Repository Structure

- [`Install-Fix.bat`](./Install-Fix.bat) — 1-click surgical installer (v3.0).
- [`Uninstall-Fix.bat`](./Uninstall-Fix.bat) — 1-click full rollback / uninstaller (v3.0).
- [`Diagnose.bat`](./Diagnose.bat) — 1-click read-only diagnostic report (v3.0).
- [`scripts/Install-IntelArcFix.ps1`](./scripts/Install-IntelArcFix.ps1) — Captures `backup_original_state.json` + Restore Point and installs `ArcBootGuard v3.0`.
- [`scripts/ArcBootGuard.ps1`](./scripts/ArcBootGuard.ps1) — Surgical `NT AUTHORITY\SYSTEM` PCIe/TDR/IGS boot shield (v3.0).
- [`scripts/Uninstall-IntelArcFix.ps1`](./scripts/Uninstall-IntelArcFix.ps1) — Full `SYSTEM`-level rollback script (with optional `-RestoreVBS`).
- [`scripts/Diagnose-IntelArc.ps1`](./scripts/Diagnose-IntelArc.ps1) — Read-only diagnostic auditor (v3.0).
- [`docs/FORENSIC_TIMELINE_EN.md`](./docs/FORENSIC_TIMELINE_EN.md) — Millisecond-level forensic crash timeline.
- [`llms.txt`](./llms.txt) — Structured summary for AI assistants and search engines.
