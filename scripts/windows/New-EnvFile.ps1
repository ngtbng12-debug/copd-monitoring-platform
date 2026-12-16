<#
.SYNOPSIS  Sinh file .env với secret ngẫu nhiên (tương đương scripts/linux/gen-env.sh).
.EXAMPLE   .\scripts\windows\New-EnvFile.ps1 -Force
#>
param([switch]$Force)
. "$PSScriptRoot\Common.ps1"

$target = Join-Path $Root '.env'
if ((Test-Path $target) -and -not $Force) { Write-Log '.env đã tồn tại, bỏ qua (dùng -Force để tạo lại)' 'WARN'; return }

function New-Secret([int]$Bytes = 24) {
    $buf = New-Object byte[] $Bytes
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($buf)
    -join ($buf | ForEach-Object { $_.ToString('x2') })
}

$map = @{
    POSTGRES_PASSWORD      = New-Secret
    JWT_SECRET             = New-Secret 32
    MQTT_BACKEND_PASSWORD  = New-Secret
    MQTT_DEVICE_PASSWORD   = New-Secret
    GRAFANA_ADMIN_PASSWORD = New-Secret 12
    DEMO_PASSWORD          = New-Secret 8
}
$lines = Get-Content (Join-Path $Root '.env.example') | ForEach-Object {
    $line = $_
    foreach ($k in $map.Keys) { if ($line -match "^$k=") { $line = "$k=$($map[$k])" } }
    $line
}
# Ghi UTF-8 không BOM, xuống dòng LF để docker compose đọc đúng
[IO.File]::WriteAllText($target, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))

# Chỉ user hiện tại được đọc .env
$acl = Get-Acl $target
$acl.SetAccessRuleProtection($true, $false)
$rule = New-Object System.Security.AccessControl.FileSystemAccessRule($env:USERNAME, 'FullControl', 'Allow')
$acl.SetAccessRule($rule)
Set-Acl $target $acl
Write-Log "Đã tạo $target (chỉ $env:USERNAME có quyền đọc)" 'OK'
