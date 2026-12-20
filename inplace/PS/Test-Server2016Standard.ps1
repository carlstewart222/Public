<#
.SYNOPSIS
    Shows the Windows Server version, confirms it is Windows Server 2016 Standard,
    and writes SUCCESS or FAILURE to C:\INPLACE\CheckOS.txt.

.DESCRIPTION
    Checks three things, all of which must match:
      - Product name contains "Windows Server 2016"
      - Build number is 14393 (the only Server 2016 build)
      - Edition ID is ServerStandard (Evaluation editions report ServerStandardEval and fail)

    The result file is overwritten on each run. Its first line is SUCCESS or FAILURE,
    followed by the reason and the version details.

    Exit codes:
        0 = Windows Server 2016 Standard
        1 = something else (or the check itself failed)
#>
[CmdletBinding()]
param(
    [string]$OutputFile = 'C:\INPLACE\CheckOS.txt'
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
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
}
catch {
    Write-Result -Success $false -Reason "Could not read OS information: $($_.Exception.Message)"
    exit 1
}

$info = [pscustomobject]@{
    ComputerName     = $env:COMPUTERNAME
    ProductName      = $os.Caption
    Version          = $os.Version
    BuildNumber      = $os.BuildNumber
    UpdateBuild      = $cv.UBR                # patch level, e.g. 14393.7428
    EditionID        = $cv.EditionID          # ServerStandard / ServerDatacenter / ...
    InstallationType = $cv.InstallationType   # 'Server' (Desktop Experience) or 'Server Core'
    Architecture     = $os.OSArchitecture
}

$info | Format-List

$isServer2016 = ($os.Caption -match 'Windows Server 2016') -and ($os.BuildNumber -eq '14393')
$isStandard   = ($cv.EditionID -eq 'ServerStandard')

if ($isServer2016 -and $isStandard) {
    Write-Result -Success $true -Info $info `
        -Reason "$($info.ComputerName) is Windows Server 2016 Standard (build $($info.BuildNumber).$($info.UpdateBuild))."
    exit 0
}

if (-not $isServer2016) {
    $reason = "This is '$($os.Caption)' (build $($os.BuildNumber)), not Windows Server 2016."
}
else {
    $reason = "This is Windows Server 2016, but the edition is '$($cv.EditionID)', not Standard."
}
Write-Result -Success $false -Reason $reason -Info $info
exit 1
