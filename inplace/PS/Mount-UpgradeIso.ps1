<#
.SYNOPSIS
    Verifies the checksum of C:\INPLACE\WININPLACE22.ISO against an expected value,
    then mounts the ISO as drive I:. Writes SUCCESS or FAILURE to C:\INPLACE\CheckISO.txt.

.DESCRIPTION
    Set the expected checksum in $ExpectedHash below (or pass -ExpectedHash).
    The ISO is mounted only if the checksum matches.

    Exit codes:
        0 = checksum matched and the ISO is mounted on I:
        1 = something failed (see C:\INPLACE\CheckISO.txt)
        2 = not run as Administrator

.EXAMPLE
    .\Mount-UpgradeIso.ps1
.EXAMPLE
    .\Mount-UpgradeIso.ps1 -ExpectedHash <sha256-hash-from-your-download-source>
#>
[CmdletBinding()]
param(
    # ===== Set the expected checksum of the ISO here =====
    [string]$ExpectedHash = 'PUT-THE-EXPECTED-SHA256-HASH-HERE',

    [ValidateSet('SHA256', 'SHA1', 'SHA384', 'SHA512', 'MD5')]
    [string]$Algorithm   = 'SHA256',
    [string]$IsoPath     = 'C:\INPLACE\WININPLACE22.ISO',
    [string]$DriveLetter = 'I',
    [string]$OutputFile  = 'C:\INPLACE\CheckISO.txt'
)

$DriveLetter = $DriveLetter.TrimEnd(':').ToUpper()
$details = [ordered]@{
    ComputerName = $env:COMPUTERNAME
    IsoPath      = $IsoPath
    Algorithm    = $Algorithm
    ExpectedHash = $ExpectedHash.ToUpper()
    ActualHash   = ''
    HashMatch    = $false
    MountedAs    = ''
}

function Write-Result {
    param([bool]$Success, [string]$Reason)

    $outDir = Split-Path -Path $OutputFile -Parent
    if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

    $status = if ($Success) { 'SUCCESS' } else { 'FAILURE' }
    $lines = @(
        $status
        "Reason      : $Reason"
        "Checked at  : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        ''
        ([pscustomobject]$details | Format-List | Out-String).Trim()
    )
    $lines | Set-Content -Path $OutputFile -Encoding UTF8

    $color = if ($Success) { 'Green' } else { 'Red' }
    Write-Host "$status - $Reason" -ForegroundColor $color
    Write-Host "Result written to $OutputFile"
}

function Stop-WithFailure([string]$Reason) {
    Write-Result -Success $false -Reason $Reason
    exit 1
}

# --- Must run elevated (mounting and changing drive letters needs admin) ------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'This script must be run as Administrator.' -ForegroundColor Red
    exit 2
}

# --- 1. Checksum --------------------------------------------------------------
if ($ExpectedHash -notmatch '^[0-9A-Fa-f]+$') {
    Stop-WithFailure 'No valid expected hash set. Edit $ExpectedHash in the script or pass -ExpectedHash.'
}
if (-not (Test-Path $IsoPath)) {
    Stop-WithFailure "ISO not found: $IsoPath"
}

Write-Host "Calculating $Algorithm checksum of $IsoPath (this can take a few minutes)..."
try {
    $actualHash = (Get-FileHash -Path $IsoPath -Algorithm $Algorithm -ErrorAction Stop).Hash
}
catch {
    Stop-WithFailure "Could not calculate the checksum: $($_.Exception.Message)"
}

$details.ActualHash = $actualHash
$ChecksumVerified   = ($actualHash -eq $ExpectedHash.ToUpper())
$details.HashMatch  = $ChecksumVerified

Write-Host "Expected : $($ExpectedHash.ToUpper())"
Write-Host "Actual   : $actualHash"

if (-not $ChecksumVerified) {
    Stop-WithFailure 'Checksum does NOT match. The ISO may be corrupt or the wrong file. It was not mounted.'
}
Write-Host 'Checksum matches.' -ForegroundColor Green

# --- 2. Mount the ISO as I: ---------------------------------------------------
try {
    $fullIsoPath = (Resolve-Path $IsoPath).Path
    $image = Get-DiskImage -ImagePath $fullIsoPath -ErrorAction Stop

    # Already mounted on I:? Then nothing to do.
    if ($image.Attached) {
        $current = ($image | Get-Volume).DriveLetter
        if ($current -eq $DriveLetter) {
            $details.MountedAs = "${DriveLetter}:"
            Write-Result -Success $true -Reason "Checksum matches and the ISO is already mounted on ${DriveLetter}:."
            exit 0
        }
    }

    # Make sure I: isn't taken by something else
    $inUse = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='${DriveLetter}:'"
    if ($inUse) {
        Stop-WithFailure "Drive ${DriveLetter}: is already in use ($($inUse.Description)). Free it and run the script again."
    }

    # Mount without a letter (or reuse the existing mount), then assign I:.
    # Mount-DiskImage can't pick a letter itself, and ISO volumes have no partition,
    # so the letter is set through Win32_Volume.
    if (-not $image.Attached) {
        $image = Mount-DiskImage -ImagePath $fullIsoPath -NoDriveLetter -PassThru -ErrorAction Stop
    }
    $volumePath = ($image | Get-Volume).Path      # \\?\Volume{GUID}\
    $cimVolume  = Get-CimInstance -ClassName Win32_Volume | Where-Object { $_.DeviceID -eq $volumePath }
    if (-not $cimVolume) { throw 'Could not find the mounted ISO volume.' }

    Set-CimInstance -InputObject $cimVolume -Property @{ DriveLetter = "${DriveLetter}:" } -ErrorAction Stop

    # Confirm
    Start-Sleep -Seconds 2
    if (-not (Test-Path "${DriveLetter}:\setup.exe")) {
        throw "The ISO was mounted but ${DriveLetter}:\setup.exe was not found."
    }
    $details.MountedAs = "${DriveLetter}:"
}
catch {
    Stop-WithFailure "Checksum matches, but mounting the ISO as ${DriveLetter}: failed: $($_.Exception.Message)"
}

Write-Result -Success $true -Reason "Checksum matches and the ISO is mounted on ${DriveLetter}:."
exit 0
