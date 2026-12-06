# Открывает порт ноды на конкретном адресе этого компьютера.
# WSL слушает localhost Windows. Ни туннель, ни LAN-адрес сами туда не попадают.
# Каждая команда добавляет свою запись и не удаляет остальные.
# Запуск от администратора:
#   .\scripts\windows\expose-port.ps1 -ListenAddress 10.10.0.2 -Port 8010
#   .\scripts\windows\expose-port.ps1 -ListenAddress 192.168.1.6 -Port 8010
param(
    [Parameter(Mandatory = $true)]
    [string] $ListenAddress,
    [int] $Port = 8010
)

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error "Нужен PowerShell от администратора."
    exit 1
}

netsh interface portproxy delete v4tov4 listenaddress=$ListenAddress listenport=$Port | Out-Null
netsh interface portproxy add v4tov4 listenaddress=$ListenAddress listenport=$Port connectaddress=127.0.0.1 connectport=$Port
if ($LASTEXITCODE -ne 0) {
    Write-Error "portproxy не записался."
    exit 1
}

$ruleName = "demo-vllm $ListenAddress $Port"
$existing = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
if (-not $existing) {
    New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort $Port | Out-Null
}

Write-Output "С $ListenAddress`:$Port трафик идёт на 127.0.0.1:$Port"
netsh interface portproxy show v4tov4
