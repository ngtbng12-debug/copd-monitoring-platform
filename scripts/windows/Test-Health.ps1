<#
.SYNOPSIS  Kiểm tra sức khoẻ hệ thống; exit 1 nếu có thành phần lỗi (dùng được cho Task Scheduler/giám sát).
#>
. "$PSScriptRoot\Common.ps1"
$envVars = Import-DotEnv
$port = if ($envVars.HTTP_PORT) { $envVars.HTTP_PORT } else { 8080 }
$failed = $false

foreach ($svc in 'postgres', 'mosquitto', 'backend', 'nginx') {
    $health = (& docker compose --project-directory $Root ps --format '{{.Health}}' $svc 2>$null)
    if ($health -eq 'healthy') { Write-Log "$svc : healthy" 'OK' } else { Write-Log "$svc : $health" 'ERROR'; $failed = $true }
}
try {
    $h = Invoke-RestMethod "http://localhost:$port/health" -TimeoutSec 5
    Write-Log "API /health OK, mqtt_connected=$($h.mqtt_connected)" 'OK'
    if (-not $h.mqtt_connected) { $failed = $true }
    Invoke-RestMethod "http://localhost:$port/ready" -TimeoutSec 5 | Out-Null
    Write-Log 'API /ready OK (DB truy cập được)' 'OK'
} catch { Write-Log "API lỗi: $($_.Exception.Message)" 'ERROR'; $failed = $true }

$drive = Get-PSDrive -Name ($Root.Substring(0, 1))
$pct = [math]::Round($drive.Used / ($drive.Used + $drive.Free) * 100)
if ($pct -lt 85) { Write-Log "Ổ đĩa $($drive.Name): $pct%" 'OK' } else { Write-Log "Ổ đĩa $($drive.Name) sắp đầy: $pct%" 'WARN'; $failed = $true }

if ($failed) {
    Write-EventLog -LogName Application -Source 'COPD' -EventId 1001 -EntryType Error -Message 'COPD healthcheck failed' -ErrorAction SilentlyContinue
    exit 1
}
