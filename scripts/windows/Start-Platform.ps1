<#
.SYNOPSIS  Dựng toàn hệ thống trên Windows bằng docker compose.
.EXAMPLE   .\scripts\windows\Start-Platform.ps1 -Demo -Monitoring
#>
param([switch]$Demo, [switch]$Monitoring)
. "$PSScriptRoot\Common.ps1"
if (-not (Test-Path (Join-Path $Root '.env'))) { & "$PSScriptRoot\New-EnvFile.ps1" }
$profiles = @()
if ($Demo) { $profiles += '--profile', 'demo' }
if ($Monitoring) { $profiles += '--profile', 'monitoring' }
Invoke-Compose @profiles up -d --build --wait
& "$PSScriptRoot\Test-Health.ps1"
