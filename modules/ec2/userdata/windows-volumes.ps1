<powershell>
Start-Transcript -Path "C:\Windows\Temp\volume-setup.log" -Append

Write-Output "=== Volume setup started: $(Get-Date) ==="
 
# ============================================================
#  CLIENT VALUES - sirf ye section edit karo
#  Example: @{ Device='xvdf'; Letter='D'; Size=100 }
#  Letter khali ya Size 0 = slot skip
#  Device aur Size wahi rakho jo Terraform me volume ka hai
# ============================================================
$slots = @(
  @{ Device='xvdf'; Letter='D'; Size=50 },
  @{ Device='xvdg'; Letter='E'; Size=60 },
  @{ Device='xvdh'; Letter=''; Size=0 },
  @{ Device='xvdi'; Letter=''; Size=0 },
  @{ Device='xvdj'; Letter=''; Size=0 },
  @{ Device='xvdk'; Letter=''; Size=0 },
  @{ Device='xvdl'; Letter=''; Size=0 },
  @{ Device='xvdm'; Letter=''; Size=0 },
  @{ Device='xvdn'; Letter=''; Size=0 },
  @{ Device='xvdo'; Letter=''; Size=0 },
  @{ Device='xvdp'; Letter=''; Size=0 }
)
# ====================== EDIT END ============================

foreach ($s in $slots) {
  $s.Key = ($s.Device -replace '^/dev/', '' -replace '^(xvd|sd)', '').ToLower()
}

# Only slots with size > 0 and a drive letter are active
$wanted = @($slots | Where-Object { $_.Letter -ne '' -and $_.Size -gt 0 })
Write-Output "Configured additional drives: $($wanted.Count)"

if ($wanted.Count -eq 0) {
  Write-Output "No additional drives configured - only C: present, nothing to do"
  Stop-Transcript
  exit 0
}

# Auto retry: jab tak sab drives set na ho, har boot par ye script dobara chalegi
$taskName = 'VolumeSetupRetry'
$retryScript = 'C:\Windows\volume-setup.ps1'
if ($PSCommandPath -and $PSCommandPath -ne $retryScript) { Copy-Item $PSCommandPath $retryScript -Force }
if (Test-Path $retryScript) {
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File $retryScript"
  Register-ScheduledTask -TaskName $taskName -Action $action -Trigger (New-ScheduledTaskTrigger -AtStartup) -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
} else {
  Write-Output "WARNING: script path not found, auto retry not registered"
}

# Wait until all data disks are visible to the OS
for ($i = 1; $i -le 120; $i++) {
  $count = @(Get-Disk).Count
  Write-Output "Attempt $i/120 - disks detected: $count"
  if ($count -ge ($wanted.Count + 1)) { break }
  Start-Sleep -Seconds 5
}

# Bring offline / read-only disks online
Get-Disk | Where-Object { $_.IsOffline } | ForEach-Object {
  Set-Disk -Number $_.Number -IsOffline $false
  Set-Disk -Number $_.Number -IsReadOnly $false
}

$raw = @(Get-Disk | Where-Object { $_.PartitionStyle -eq 'RAW' })
Write-Output "RAW disks found: $($raw.Count)"

# Map a Windows disk to its AWS device key (xvdf -> 'f') using the EBS NVMe tool
$ebsTool = "C:\ProgramData\Amazon\Tools\ebsnvme-id.exe"
function Get-DeviceKey($disk) {
  if (Test-Path $ebsTool) {
    $out = & $ebsTool $disk.Number 2>$null
    foreach ($line in $out) {
      if ($line -match 'Device Name:\s*(\S+)') {
        $n = $Matches[1] -replace '^/dev/', ''
        return ($n -replace '^(xvd|sd)', '').ToLower()
      }
    }
  }
  return $null
}

$keyByDisk = @{}
foreach ($d in $raw) {
  $k = Get-DeviceKey $d
  if ($k) {
    $keyByDisk[$d.Number] = $k
    Write-Output "Disk $($d.Number) -> AWS device key: $k"
  }
}

$used = @()
$failed = 0

foreach ($s in $wanted) {
  $letter = ($s.Letter -replace '[^A-Za-z]', '').ToUpper()
  Write-Output ""
  Write-Output "=== Slot xvd$($s.Key) -> drive '$letter' ($($s.Size) GB) ==="

  if ($letter.Length -ne 1 -or $letter -eq 'C') {
    Write-Output "WARNING: invalid drive letter '$($s.Letter)', skipping"
    $failed++
    continue
  }
  $volume = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
  if ($volume -and $volume.FileSystemLabel -eq "Data_$letter") {
    Write-Output "Drive $letter already set up"
    continue
  }
  if ($volume) {
    Write-Output "WARNING: drive letter $letter is already in use, skipping"
    $failed++
    continue
  }

  $disk = $null

  # 1. Match by AWS device name
  foreach ($d in $raw) {
    if ($used -contains $d.Number) { continue }
    if ($keyByDisk[$d.Number] -eq $s.Key) { $disk = $d; break }
  }

  # 2. Fallback: unique size match among disks with no known device name
  if (-not $disk) {
    $m = @($raw | Where-Object {
      ($used -notcontains $_.Number) -and
      (-not $keyByDisk.ContainsKey($_.Number)) -and
      ([math]::Round($_.Size / 1GB) -eq $s.Size)
    })
    if ($m.Count -eq 1) { $disk = $m[0] }
  }

  if (-not $disk) {
    Write-Output "WARNING: could not resolve a disk for slot xvd$($s.Key), skipping"
    $failed++
    continue
  }

  $used += $disk.Number

  try {
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT -ErrorAction Stop
    New-Partition -DiskNumber $disk.Number -DriveLetter $letter -UseMaximumSize -ErrorAction Stop |
      Format-Volume -FileSystem NTFS -NewFileSystemLabel "Data_$letter" -Confirm:$false -ErrorAction Stop | Out-Null
    Write-Output "SUCCESS: disk $($disk.Number) formatted as drive $letter"
  } catch {
    Write-Output "ERROR: failed to set up drive $letter - $($_.Exception.Message)"
    $failed++
  }
}

Write-Output ""
Get-Volume | Format-Table -AutoSize | Out-String | Write-Output

if ($failed -gt 0) {
  Write-Output "Volume setup finished with $failed warning/error(s). Next reboot par retry hoga."
} else {
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
  Write-Output "Volume setup completed successfully."
}
Write-Output "=== Volume setup finished: $(Get-Date) ==="
Stop-Transcript
</powershell>
