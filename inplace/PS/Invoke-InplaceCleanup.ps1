<#
.SYNOPSIS
    Post-upgrade cleanup:
      1. Zips C:\INPLACE\Logs to the root of C:
      2. Deletes C:\INPLACE (only if the zip was created and verified)
      3. Writes a registry value (path, name, value and type are all parameters)
      4. Deletes the local admin user IPAdmin

.DESCRIPTION
    Because C:\INPLACE is deleted, this script's own log is written to the root
    of C: next to the zip.

    Supports -WhatIf: shows what would happen without changing anything.

    Exit codes:
        0 = every step succeeded
        1 = one or more steps failed (see the log)
        2 = not run as Administrator

.EXAMPLE
    .\Invoke-InplaceCleanup.ps1 -WhatIf
.EXAMPLE
    .\Invoke-InplaceCleanup.ps1
.EXAMPLE
    .\Invoke-InplaceCleanup.ps1 -RegPath 'HKLM:\SOFTWARE\Contoso\Upgrade' -RegName 'Server2022' -RegValue 1 -RegType DWord
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$InplacePath = 'C:\INPLACE',
    [string]$ZipFolder   = 'C:\',

    # Registry value to write
    [string]$RegPath  = 'HKLM:\SOFTWARE\InPlaceUpgrade',
    [string]$RegName  = 'Status',
    [string]$RegValue = 'Completed',
    [ValidateSet('String', 'ExpandString', 'DWord', 'QWord', 'MultiString')]
    [string]$RegType  = 'String',

    # Local user to delete
    [string]$UserName = 'IPAdmin'
)

$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogsDir = Join-Path $InplacePath 'Logs'
$ZipFile = Join-Path $ZipFolder ("INPLACE-Logs-{0}-{1}.zip" -f $env:COMPUTERNAME, $stamp)
$LogFile = Join-Path $ZipFolder ("INPLACE-Cleanup-{0}.log" -f $stamp)

$failures = 0

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','WARN','ERROR','OK')][string]$Level = 'INFO')
    $line = "{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}" -f (Get-Date), $Level, $Message
    if (-not $WhatIfPreference) { Add-Content -Path $LogFile -Value $line -WhatIf:$false }
    $color = @{ INFO = 'Gray'; WARN = 'Yellow'; ERROR = 'Red'; OK = 'Green' }[$Level]
    Write-Host $line -ForegroundColor $color
}

# --- Must run elevated --------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'This script must be run as Administrator.' -ForegroundColor Red
    exit 2
}

# Move out of C:\INPLACE in case the script was started from inside it,
# otherwise the folder can't be deleted.
Set-Location -Path $env:SystemDrive\

Write-Log "Cleanup started on $env:COMPUTERNAME. Log: $LogFile"

# --- 1. Zip C:\INPLACE\Logs ---------------------------------------------------
$zipOk = $false
if (-not (Test-Path $LogsDir)) {
    Write-Log "Logs folder not found: $LogsDir. Nothing to zip." 'ERROR'
    $failures++
}
elseif ($PSCmdlet.ShouldProcess($LogsDir, "Zip to $ZipFile")) {
    try {
        $sourceFiles = @(Get-ChildItem -Path $LogsDir -Recurse -File -Force)
        Write-Log "Zipping $($sourceFiles.Count) file(s) from $LogsDir to $ZipFile"

        # Use .NET directly: Compress-Archive in PowerShell 5.1 fails on files over 2 GB
        # and on files another process has open.
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory(
            $LogsDir, $ZipFile, [System.IO.Compression.CompressionLevel]::Optimal, $true)

        # Verify: the zip opens and holds as many files as the source folder
        $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipFile)
        try {
            $zipFileCount = @($zip.Entries | Where-Object { $_.Name -ne '' }).Count
        } finally {
            $zip.Dispose()
        }

        if ($zipFileCount -eq $sourceFiles.Count) {
            $sizeMB = [math]::Round((Get-Item $ZipFile).Length / 1MB, 2)
            Write-Log "Zip verified: $zipFileCount file(s), $sizeMB MB." 'OK'
            $zipOk = $true
        } else {
            Write-Log "Zip verification failed: source has $($sourceFiles.Count) file(s), zip has $zipFileCount." 'ERROR'
            $failures++
        }
    }
    catch {
        Write-Log "Zipping failed: $($_.Exception.Message)" 'ERROR'
        $failures++
    }
}

# --- 2. Delete C:\INPLACE (only if the zip is good) ---------------------------
if ($WhatIfPreference) {
    $PSCmdlet.ShouldProcess($InplacePath, 'Delete folder (only if the zip is verified)') | Out-Null
}
elseif (-not $zipOk) {
    Write-Log "Skipping deletion of $InplacePath because the logs were not zipped successfully." 'WARN'
}
elseif ($PSCmdlet.ShouldProcess($InplacePath, 'Delete folder')) {
    try {
        Remove-Item -Path $InplacePath -Recurse -Force -ErrorAction Stop
        Write-Log "Deleted $InplacePath." 'OK'
    }
    catch {
        Write-Log "Could not delete ${InplacePath}: $($_.Exception.Message)" 'ERROR'
        $failures++
    }
}

# --- 3. Write the registry value ---------------------------------------------
if ($PSCmdlet.ShouldProcess("$RegPath\$RegName", "Set $RegType value '$RegValue'")) {
    try {
        if (-not (Test-Path $RegPath)) {
            New-Item -Path $RegPath -Force -ErrorAction Stop | Out-Null
        }

        switch ($RegType) {
            'DWord'       { $typedValue = [int]$RegValue }
            'QWord'       { $typedValue = [long]$RegValue }
            'MultiString' { $typedValue = [string[]]($RegValue -split ';') }   # separate entries with ;
            default       { $typedValue = $RegValue }
        }

        New-ItemProperty -Path $RegPath -Name $RegName -Value $typedValue -PropertyType $RegType -Force -ErrorAction Stop | Out-Null

        $readBack = (Get-ItemProperty -Path $RegPath -Name $RegName -ErrorAction Stop).$RegName
        Write-Log "Registry value set: $RegPath\$RegName = $($readBack -join ';') ($RegType)" 'OK'
    }
    catch {
        Write-Log "Could not write registry value ${RegPath}\${RegName}: $($_.Exception.Message)" 'ERROR'
        $failures++
    }
}

# --- 4. Delete the local user -----------------------------------------------
$currentUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name.Split('\')[-1]
$user = Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue

if (-not $user) {
    Write-Log "Local user '$UserName' does not exist. Nothing to delete." 'WARN'
}
elseif ($currentUser -eq $UserName) {
    Write-Log "This script is running as '$UserName', so it won't delete that account. Run it as a different administrator." 'ERROR'
    $failures++
}
elseif ($PSCmdlet.ShouldProcess($UserName, 'Delete local user')) {
    try {
        Remove-LocalUser -Name $UserName -ErrorAction Stop
        if (Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue) {
            throw 'the account still exists after removal.'
        }
        Write-Log "Deleted local user '$UserName'." 'OK'
        Write-Log "Its profile folder (if any) under C:\Users was left in place." 'INFO'
    }
    catch {
        Write-Log "Could not delete local user '$UserName': $($_.Exception.Message)" 'ERROR'
        $failures++
    }
}

# --- Summary ------------------------------------------------------------------
if ($WhatIfPreference) {
    Write-Host 'WhatIf run: nothing was changed.' -ForegroundColor Yellow
    exit 0
}
if ($failures -eq 0) {
    Write-Log 'Cleanup completed successfully.' 'OK'
    exit 0
}
Write-Log "Cleanup finished with $failures failure(s). See $LogFile." 'ERROR'
exit 1
