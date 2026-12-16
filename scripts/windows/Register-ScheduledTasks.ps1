<#
.SYNOPSIS  Đăng ký Windows Task Scheduler: backup DB 02:00 hằng ngày và health check mỗi 5 phút.
.NOTES     Chạy với quyền Administrator.
#>
. "$PSScriptRoot\Common.ps1"
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$tasks = @(
    @{ Name = 'COPD-Backup';      Script = 'Backup-Database.ps1'; Trigger = New-ScheduledTaskTrigger -Daily -At 2am },
    @{ Name = 'COPD-HealthCheck'; Script = 'Test-Health.ps1';     Trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5) }
)
foreach ($t in $tasks) {
    $action = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\$($t.Script)`""
    Register-ScheduledTask -TaskName $t.Name -Action $action -Trigger $t.Trigger -RunLevel Highest -Force | Out-Null
    Write-Log "Đã đăng ký task $($t.Name)" 'OK'
}
