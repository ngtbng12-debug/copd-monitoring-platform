<#
.SYNOPSIS  Chuẩn bị Windows Server 2019/2022 (hoặc Windows 10/11) để chạy hệ thống: kiểm tra ảo hoá,
           bật WSL2/Hyper-V, kiểm tra Docker, mở firewall cho HTTP và MQTT.
.NOTES     Chạy PowerShell "Run as Administrator".
#>
param([int]$HttpPort = 8080, [int]$MqttPort = 1883)
. "$PSScriptRoot\Common.ps1"

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Cần chạy với quyền Administrator' }

$os = Get-CimInstance Win32_OperatingSystem
Write-Log "OS: $($os.Caption) build $($os.BuildNumber)"
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
Write-Log "Ảo hoá phần cứng (VT-x/AMD-V) bật trong firmware: $($cpu.VirtualizationFirmwareEnabled)"

$features = if ($os.ProductType -eq 1) {
    @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform')          # Windows client
} else {
    @('Microsoft-Hyper-V', 'Containers')                                       # Windows Server
}
$needReboot = $false
foreach ($f in $features) {
    $state = (Get-WindowsOptionalFeature -Online -FeatureName $f -ErrorAction SilentlyContinue).State
    if ($state -ne 'Enabled') {
        Write-Log "Bật feature $f"
        $r = Enable-WindowsOptionalFeature -Online -FeatureName $f -All -NoRestart
        if ($r.RestartNeeded) { $needReboot = $true }
    } else { Write-Log "$f đã bật" 'OK' }
}

if (Get-Command docker -ErrorAction SilentlyContinue) {
    Write-Log "Docker: $(docker --version)" 'OK'
} else {
    Write-Log 'Chưa có Docker. Windows client: cài Docker Desktop. Windows Server: cài Docker Engine/Mirantis hoặc dùng VM Linux.' 'WARN'
}

foreach ($rule in @(@{Name='COPD-HTTP'; Port=$HttpPort}, @{Name='COPD-MQTT'; Port=$MqttPort})) {
    if (-not (Get-NetFirewallRule -DisplayName $rule.Name -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName $rule.Name -Direction Inbound -Protocol TCP -LocalPort $rule.Port -Action Allow -Profile Domain,Private | Out-Null
        Write-Log "Mở firewall TCP $($rule.Port) ($($rule.Name)) cho mạng Domain/Private" 'OK'
    }
}
if ($needReboot) { Write-Log 'Cần khởi động lại máy để hoàn tất bật feature' 'WARN' }
