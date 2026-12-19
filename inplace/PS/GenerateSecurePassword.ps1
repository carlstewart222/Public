$Password = Read-Host "Enter Password" -AsSecureString

$Password | ConvertFrom-SecureString | Set-Content C:\INPLACE\SPW.txt
