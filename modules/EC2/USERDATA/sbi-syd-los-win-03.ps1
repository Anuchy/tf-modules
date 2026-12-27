<powershell>

$ErrorActionPreference = "Stop"

Enable-PSRemoting -Force

Set-Service WinRM -StartupType Automatic
Start-Service WinRM

New-NetFirewallRule `
-Name "WinRM-HTTP" `
-DisplayName "WinRM HTTP" `
-Protocol TCP `
-LocalPort 5985 `
-Action Allow `
-ErrorAction SilentlyContinue

New-NetFirewallRule `
-Name "SQLServer" `
-DisplayName "SQL Server" `
-Protocol TCP `
-LocalPort 1433 `
-Action Allow `
-ErrorAction SilentlyContinue

Install-WindowsFeature SNMP-Service -IncludeManagementTools

Set-Service SNMP -StartupType Automatic
Start-Service SNMP

New-Item `
-Path "HKLM:\SYSTEM\CurrentControlSet\Services\SNMP\Parameters\ValidCommunities" `
-Force

Set-ItemProperty `
-Path "HKLM:\SYSTEM\CurrentControlSet\Services\SNMP\Parameters\ValidCommunities" `
-Name "sbi123" `
-Value 4 `
-Type DWord

$Pwd = ConvertTo-SecureString "sbi@W1nd0ws2024" -AsPlainText -Force

if (-not (Get-LocalUser -Name "svc-discover" -ErrorAction SilentlyContinue)) {
    New-LocalUser -Name "svc-discover" -Password $Pwd
}

Add-LocalGroupMember `
-Group "Administrators" `
-Member "svc-discover" `
-ErrorAction SilentlyContinue

Write-Host "SQL Server Express installation required manually."

$sqlService = Get-Service -Name "MSSQL`$SQLEXPRESS" -ErrorAction SilentlyContinue

if ($sqlService -and $sqlService.Status -eq "Running") {

    sqlcmd -S localhost\SQLEXPRESS -E -Q "
    CREATE DATABASE sbi_LoanOrigination;
    CREATE DATABASE sbi_CustomerMaster;
    CREATE DATABASE sbi_Collateral;
    "
}

</powershell>
