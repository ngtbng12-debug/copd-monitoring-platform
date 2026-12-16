<#
.SYNOPSIS  Backup PostgreSQL ra file .sql (nén .zip), xoá bản cũ hơn RetentionDays.
.EXAMPLE   .\scripts\windows\Backup-Database.ps1 -BackupDir D:\backups\copd -RetentionDays 14
#>
param([string]$BackupDir = (Join-Path (Resolve-Path "$PSScriptRoot\..\..") 'backups'), [int]$RetentionDays = 7)
. "$PSScriptRoot\Common.ps1"
$envVars = Import-DotEnv
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$sql = Join-Path $BackupDir "copd_$stamp.sql"

& docker compose --project-directory $Root exec -T postgres pg_dump -U $envVars.POSTGRES_USER -d $envVars.POSTGRES_DB --no-owner --clean --if-exists |
    Out-File -FilePath $sql -Encoding utf8
if ($LASTEXITCODE -ne 0 -or (Get-Item $sql).Length -eq 0) { throw 'pg_dump thất bại' }
Compress-Archive -Path $sql -DestinationPath "$sql.zip" -Force
Remove-Item $sql
Write-Log "Backup: $sql.zip ($([math]::Round((Get-Item "$sql.zip").Length / 1KB)) KB)" 'OK'

Get-ChildItem $BackupDir -Filter 'copd_*.sql.zip' |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$RetentionDays) } |
    ForEach-Object { Write-Log "Xoá backup cũ $($_.Name)"; Remove-Item $_.FullName }
