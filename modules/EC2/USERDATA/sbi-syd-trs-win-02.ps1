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
-Name "Treasury-8080" `
-DisplayName "Treasury App 8080" `
-Protocol TCP `
-LocalPort 8080 `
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

Install-WindowsFeature Web-Server -IncludeManagementTools

Set-Service W3SVC -StartupType Automatic
Start-Service W3SVC

$scriptPath = "C:\TreasuryApp.ps1"

@'
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://+:8080/")
$listener.Start()

while ($listener.IsListening) {
    $context = $listener.GetContext()
    $response = $context.Response

    $buffer = [System.Text.Encoding]::UTF8.GetBytes("Treasury App Running")

    $response.ContentLength64 = $buffer.Length
    $response.OutputStream.Write($buffer, 0, $buffer.Length)
    $response.OutputStream.Close()
}
'@ | Out-File -FilePath $scriptPath -Encoding UTF8

$action = New-ScheduledTaskAction `
-Execute "powershell.exe" `
-Argument "-ExecutionPolicy Bypass -File C:\TreasuryApp.ps1"

$trigger = New-ScheduledTaskTrigger -AtStartup

Register-ScheduledTask `
-TaskName "TreasuryApp8080" `
-Action $action `
-Trigger $trigger `
-RunLevel Highest `
-Force

Start-ScheduledTask -TaskName "TreasuryApp8080"

</powershell>
