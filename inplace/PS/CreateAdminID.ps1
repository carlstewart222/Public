$Username = "INPLACEAdmin"
$SecurePWPath = "C:\INPLACE\SPW.txt"


$EncryptedPassword = Get-Content $SecurePWPath
$SecurePassword = $EncryptedPassword | ConvertTo-SecureString

if (-not (Get-LocalUser -Name $Username -ErrorAction SilentlyContinue))
{
    New-LocalUser `
        -Name $Username `
        -Password $SecurePassword `
        -FullName "ID created for INPLACE Upgrade" `
        -Description "Create by Powershell"

    Add-LocalGroupMember -Group "Administrators" -Member $Username

    Write-Host "Account created successfully"

}
else
{
    Write-Host "Account already exists"

}
