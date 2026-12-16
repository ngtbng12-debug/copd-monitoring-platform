# Hàm dùng chung cho script PowerShell (Windows Server / Windows 10+).
$ErrorActionPreference = 'Stop'
$Script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Write-Log([string]$Message, [string]$Level = 'INFO') {
    $color = @{ INFO = 'Cyan'; WARN = 'Yellow'; ERROR = 'Red'; OK = 'Green' }[$Level]
    Write-Host ("[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message) -ForegroundColor $color
}

function Import-DotEnv {
    $file = Join-Path $Script:Root '.env'
    if (-not (Test-Path $file)) { throw "Chưa có .env - chạy scripts\windows\New-EnvFile.ps1" }
    $vars = @{}
    Get-Content $file | Where-Object { $_ -match '^\s*[A-Z_]+=' } | ForEach-Object {
        $k, $v = $_ -split '=', 2
        $vars[$k.Trim()] = $v.Trim()
    }
    return $vars
}

function Invoke-Compose {
    & docker compose --project-directory $Script:Root -f (Join-Path $Script:Root 'docker-compose.yml') @args
    if ($LASTEXITCODE -ne 0) { throw "docker compose $args thất bại (exit $LASTEXITCODE)" }
}
