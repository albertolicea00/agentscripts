# Tune a headless Windows mini PC for remote use over RDP (power plan, fast startup, NIC power saving, RDP GPU/fps policies)
# Usage (elevated PowerShell): .\optimize-headless-minipc.ps1 [-NicName Ethernet] [-Revert]
#
# Changes applied:
#   1. Power plan -> High performance
#   2. Fast Startup -> off
#   3. Ethernet NIC: no OS power-off, EEE/ULP/K1/reduce-speed off, Wake-on-LAN magic packet on (Intel I219-V tested)
#   4. RDP policy: hardware GPU, AVC444 / hardware H.264 encode, ~60 fps
#   5. RDP policy: disconnected sessions are never ended (apps keep running)
#
# Backups go to .\optimize-backup\ (existing backups are never overwritten). Use -Revert to undo.

param(
    [string]$NicName = 'Ethernet',
    [switch]$Revert
)

$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Error 'Run this script from an elevated (Administrator) PowerShell.'
    exit 1
}

$backupDir = Join-Path $PSScriptRoot 'optimize-backup'
$tsPolicy  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$powerKey  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$nicClass  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'

# NIC advanced properties we turn off: keyword -> (tuned value, default value)
$nicTuning = [ordered]@{
    EEELinkAdvertisement   = @(0, 1)   # Energy Efficient Ethernet
    ULPMode                = @(0, 1)   # Ultra Low Power Mode
    ReduceSpeedOnPowerDown = @(0, 1)   # Reduce Speed On Power Down
    EnableK1               = @(0, 1)   # PCI Express Link Power Saving
}

function Get-NicClassKey {
    # Find the registry class key of the adapter named $NicName (matched by driver description).
    $desc = (Get-NetAdapter -Name $NicName -ErrorAction Stop).InterfaceDescription
    Get-ChildItem $nicClass -ErrorAction SilentlyContinue |
        Where-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DriverDesc -eq $desc } |
        Select-Object -First 1
}

if ($Revert) {
    Write-Host '== REVERT =='
    Remove-Item $tsPolicy -Recurse -Force -ErrorAction SilentlyContinue   # did not exist before this script

    Set-ItemProperty $powerKey HiberbootEnabled 1 -Type DWord

    $schemeFile = Join-Path $backupDir 'powerscheme.txt'
    $guid = if (Test-Path $schemeFile) { ([regex]::Match((Get-Content $schemeFile -Raw), '[0-9a-f-]{36}')).Value } else { '' }
    if ($guid) { powercfg /setactive $guid } else { powercfg /setactive SCHEME_BALANCED }

    try {
        $cls = Get-NicClassKey
        if ($cls) { Remove-ItemProperty $cls.PSPath PnPCapabilities -ErrorAction SilentlyContinue }
        foreach ($kw in $nicTuning.Keys) {
            Set-NetAdapterAdvancedProperty -Name $NicName -RegistryKeyword $kw -RegistryValue $nicTuning[$kw][1] -ErrorAction SilentlyContinue
        }
        Restart-NetAdapter -Name $NicName -ErrorAction SilentlyContinue
    } catch { Write-Warning "NIC revert: $($_.Exception.Message)" }

    Write-Host 'Reverted: RDP policies removed, Fast Startup on, previous power plan restored, NIC defaults restored.'
    exit 0
}

# --- Backups (never overwrite an existing one, so a re-run keeps the original state) ---
New-Item -ItemType Directory -Force $backupDir | Out-Null
if (-not (Test-Path "$backupDir\power.reg"))        { reg export 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power' "$backupDir\power.reg" /y | Out-Null }
if (-not (Test-Path "$backupDir\powerscheme.txt"))  { powercfg /getactivescheme | Set-Content "$backupDir\powerscheme.txt" }
Write-Host "Previous power plan: $((Get-Content "$backupDir\powerscheme.txt" -Raw).Trim())"

# --- 1. High performance power plan ---
Write-Host '[1] Power plan -> High performance'
powercfg /setactive SCHEME_MIN
if ($LASTEXITCODE -ne 0) { Write-Warning 'SCHEME_MIN not available; keeping the current plan.' }

# --- 2. Fast Startup off ---
Write-Host '[2] Fast Startup -> off'
Set-ItemProperty $powerKey HiberbootEnabled 0 -Type DWord

# --- 3. NIC power saving off + Wake-on-LAN ---
Write-Host "[3] NIC '$NicName': power saving off, Wake-on-LAN magic packet on"
try {
    # Set-NetAdapterPowerManagement is not supported by every driver (it fails on the Intel I219-V),
    # so use the registry (PnPCapabilities=24 = "allow the computer to turn off this device" cleared)
    # plus the adapter's advanced properties.
    $cls = Get-NicClassKey
    if ($cls) { Set-ItemProperty $cls.PSPath PnPCapabilities 24 -Type DWord }
    else      { Write-Warning "Could not find the registry class key for '$NicName'; skipped PnPCapabilities." }

    foreach ($kw in $nicTuning.Keys) {
        Set-NetAdapterAdvancedProperty -Name $NicName -RegistryKeyword $kw -RegistryValue $nicTuning[$kw][0] -ErrorAction Stop
    }
    Set-NetAdapterAdvancedProperty -Name $NicName -RegistryKeyword '*WakeOnMagicPacket' -RegistryValue 1 -ErrorAction Stop

    Write-Host '    Restarting the adapter (the link drops for a few seconds)...'
    Restart-NetAdapter -Name $NicName
} catch { Write-Warning "NIC: $($_.Exception.Message)" }

# --- 4. RDP: hardware GPU, AVC444, ~60 fps ---
Write-Host '[4] RDP: hardware GPU + AVC444 + ~60 fps'
New-Item $tsPolicy -Force | Out-Null
Set-ItemProperty $tsPolicy bEnumerateHWBeforeSW        1  -Type DWord   # use the hardware graphics adapter
Set-ItemProperty $tsPolicy AVC444ModePreferred         1  -Type DWord
Set-ItemProperty $tsPolicy AVCHardwareEncodePreferred  1  -Type DWord
Set-ItemProperty $tsPolicy DWMFrameInterval            15 -Type DWord   # 15 ms per frame ~ 60 fps

# --- 5. RDP: never end disconnected sessions ---
Write-Host '[5] RDP: disconnected sessions are never ended'
Set-ItemProperty $tsPolicy MaxDisconnectionTime 0 -Type DWord
Set-ItemProperty $tsPolicy fResetBroken         0 -Type DWord

Write-Host "`nDone. Disconnect and reconnect your RDP session so the RDP policies apply."
Write-Host "Check the link speed with: Get-NetAdapter '$NicName' | Select LinkSpeed"
Write-Host 'To undo: .\optimize-headless-minipc.ps1 -Revert'
