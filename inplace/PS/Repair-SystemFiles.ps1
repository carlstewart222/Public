<#
.SYNOPSIS
    Runs DISM /RestoreHealth and SFC /scannow, then reports whether each succeeded.

.DESCRIPTION
    DISM runs first so it repairs the component store that SFC uses as its repair
    source. Each tool's result is checked from its exit code and output, and the
    script ends with a summary and an exit code:
        0 = both succeeded
        1 = DISM failed
        2 = SFC failed
        3 = both failed

.PARAMETER Source
    Optional repair source for DISM, e.g. "WIM:D:\sources\install.wim:1".
    Use it when the server can't reach Windows Update.

.EXAMPLE
    .\Repair-SystemFiles.ps1
.EXAMPLE
    .\Repair-SystemFiles.ps1 -Source "WIM:D:\sources\install.wim:2"
#>
[CmdletBinding()]
param(
    [string]$Source
)

$LogDir = 'C:\RepairLogs'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$LogFile = Join-Path $LogDir ("Repair-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','WARN','ERROR','OK')][string]$Level = 'INFO')
    $line = "{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}" -f (Get-Date), $Level, $Message
    Add-Content -Path $LogFile -Value $line
    $color = @{ INFO = 'Gray'; WARN = 'Yellow'; ERROR = 'Red'; OK = 'Green' }[$Level]
    Write-Host $line -ForegroundColor $color
}

# --- Must run elevated --------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Log 'This script must be run as Administrator.' 'ERROR'
    exit 4
}

Write-Log "Log file: $LogFile"

# --- 1. DISM ------------------------------------------------------------------
$dismArgs = @('/Online', '/Cleanup-Image', '/RestoreHealth', "/LogPath:$LogDir\dism.log")
if ($Source) { $dismArgs += @("/Source:$Source", '/LimitAccess') }

Write-Log "Running: DISM.exe $($dismArgs -join ' ')  (this can take 10-30 minutes)"
$dismOutput = & DISM.exe @dismArgs
$dismExit = $LASTEXITCODE
$dismOutput | Add-Content -Path $LogFile

# 0 = success, 3010 = success but a reboot is needed
$dismOk = ($dismExit -eq 0 -or $dismExit -eq 3010) -and
          (($dismOutput -join "`n") -match 'The restore operation completed successfully|The operation completed successfully')

if ($dismOk) {
    Write-Log "DISM completed successfully (exit code $dismExit)." 'OK'
    if ($dismExit -eq 3010) { Write-Log 'DISM says a reboot is required.' 'WARN' }
} else {
    Write-Log ("DISM failed (exit code {0} / 0x{0:X8}). See $LogDir\dism.log." -f $dismExit) 'ERROR'
}

# --- 2. SFC -------------------------------------------------------------------
# sfc.exe writes UTF-16 to the console, which shows up garbled in PowerShell
# unless the console output encoding is switched to Unicode while it runs.
Write-Log 'Running: sfc /scannow  (this can take 10-20 minutes)'
$prevEncoding = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::Unicode
    $sfcOutput = & sfc.exe /scannow
    $sfcExit = $LASTEXITCODE
} finally {
    [Console]::OutputEncoding = $prevEncoding
}
# Fallback in case the encoding switch didn't take (e.g. in PowerShell ISE)
$sfcText = (($sfcOutput -join "`n") -replace "`0", '')
$sfcText | Add-Content -Path $LogFile

$sfcOk = $false
if ($sfcText -match 'did not find any integrity violations') {
    Write-Log 'SFC found no integrity violations.' 'OK'
    $sfcOk = $true
}
elseif ($sfcText -match 'found corrupt files and successfully repaired them') {
    Write-Log 'SFC found corrupt files and repaired them. A reboot is recommended.' 'OK'
    $sfcOk = $true
}
elseif ($sfcText -match 'found corrupt files but was unable to fix') {
    Write-Log 'SFC found corrupt files it could NOT fix. See C:\Windows\Logs\CBS\CBS.log.' 'ERROR'
}
elseif ($sfcText -match 'could not perform the requested operation|pending system repair') {
    Write-Log 'SFC could not run (a repair or reboot may be pending). Reboot and try again.' 'ERROR'
}
else {
    Write-Log "SFC result not recognised (exit code $sfcExit). See C:\Windows\Logs\CBS\CBS.log." 'ERROR'
}

# Keep a copy of the SFC entries from CBS.log alongside our log
try {
    Select-String -Path "$env:windir\Logs\CBS\CBS.log" -Pattern '\[SR\]' |
        ForEach-Object { $_.Line } |
        Set-Content -Path (Join-Path $LogDir 'sfc-details.txt') -Encoding UTF8
} catch {
    Write-Log "Couldn't copy SFC details from CBS.log: $($_.Exception.Message)" 'WARN'
}

# --- 3. Summary ---------------------------------------------------------------
Write-Host ''
Write-Log '===== Summary ====='
Write-Log ("DISM : {0}" -f $(if ($dismOk) { 'SUCCESS' } else { 'FAILED' })) $(if ($dismOk) { 'OK' } else { 'ERROR' })
Write-Log ("SFC  : {0}" -f $(if ($sfcOk)  { 'SUCCESS' } else { 'FAILED' })) $(if ($sfcOk)  { 'OK' } else { 'ERROR' })

$code = 0
if (-not $dismOk) { $code += 1 }
if (-not $sfcOk)  { $code += 2 }
exit $code
