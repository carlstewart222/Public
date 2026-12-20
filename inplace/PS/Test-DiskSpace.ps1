<#
.SYNOPSIS
    Confirms the C: drive has at least 40 GB free and writes SUCCESS or FAILURE
    to C:\INPLACE\CheckDisk.txt.

.DESCRIPTION
    The result file is overwritten on each run. Its first line is SUCCESS or FAILURE,
    followed by the reason and the drive details.

    Exit codes:
        0 = enough free space
        1 = not enough free space (or the check itself failed)

.EXAMPLE
    .\Test-DiskSpace.ps1
.EXAMPLE
    .\Test-DiskSpace.ps1 -MinFreeGB 50
#>
[CmdletBinding()]
param(
    [string]$Drive = 'C:',
    [int]$MinFreeGB = 40,
    [string]$OutputFile = 'C:\INPLACE\CheckDisk.txt'
)

function Write-Result {
    param([bool]$Success, [string]$Reason, [object]$Info)

    $outDir = Split-Path -Path $OutputFile -Parent
    if (-not (Test-Path $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }

    $status = if ($Success) { 'SUCCESS' } else { 'FAILURE' }
    $lines = @(
        $status
        "Reason      : $Reason"
        "Checked at  : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    )
    if ($Info) {
        $lines += ''
        $lines += ($Info | Format-List | Out-String).Trim()
    }
    $lines | Set-Content -Path $OutputFile -Encoding UTF8

    $color = if ($Success) { 'Green' } else { 'Red' }
    Write-Host "$status - $Reason" -ForegroundColor $color
    Write-Host "Result written to $OutputFile"
}

try {
    $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$Drive'" -ErrorAction Stop
    if (-not $disk) { throw "Drive $Drive was not found." }
}
catch {
    Write-Result -Success $false -Reason "Could not read drive information: $($_.Exception.Message)"
    exit 1
}

$freeGB  = [math]::Round($disk.FreeSpace / 1GB, 2)
$totalGB = [math]::Round($disk.Size / 1GB, 2)

$info = [pscustomobject]@{
    ComputerName = $env:COMPUTERNAME
    Drive        = $Drive
    TotalGB      = $totalGB
    FreeGB       = $freeGB
    UsedGB       = [math]::Round($totalGB - $freeGB, 2)
    RequiredGB   = $MinFreeGB
}

$info | Format-List

if ($freeGB -ge $MinFreeGB) {
    Write-Result -Success $true -Info $info `
        -Reason "$Drive has $freeGB GB free (required: $MinFreeGB GB)."
    exit 0
}

$shortGB = [math]::Round($MinFreeGB - $freeGB, 2)
Write-Result -Success $false -Info $info `
    -Reason "$Drive has only $freeGB GB free (required: $MinFreeGB GB, short by $shortGB GB)."
exit 1
