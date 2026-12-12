# Публикует порт WSL на адресе этого компьютера.
# portproxy на 127.0.0.1 попадает в слушатель Windows, а не в WSL.
# На Windows 10 отдельного проброса localhost в WSL для этого нет.
# Нужен текущий IPv4 eth0 (вид 172.x.x.x): после каждого старта WSL он другой.
# Запись на 127.0.0.1 скрипт не создаёт.
# Запуск от администратора, WSL уже запущен, если -ConnectAddress не передан:
#   .\scripts\windows\expose-port.ps1 -ListenAddress 10.10.0.2 -Port 8010
#   .\scripts\windows\expose-port.ps1 -ListenAddress 192.168.1.6 -Port 8011
# Повторный запуск заменяет запись этого адреса и порта. Остальные записи не трогает.
param(
    [Parameter(Mandatory = $true)]
    [string[]] $ListenAddress,
    [string[]] $Port = @("8010"),
    [string] $ConnectAddress = "",
    [string] $LogFile = ""
)

$script:Lines = New-Object System.Collections.Generic.List[string]

function Write-Log([string] $Message) {
    [void]$script:Lines.Add($Message)
    Write-Host $Message
}

function Save-Log {
    if (-not $LogFile -or $script:Lines.Count -eq 0) {
        return
    }
    try {
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllLines($LogFile, $script:Lines.ToArray(), $utf8)
    } catch {
        Write-Host $_.Exception.Message
    }
}

function Test-IPv4([string] $Ip) {
    $parts = $Ip.Split(".")
    if ($parts.Count -ne 4) {
        return $false
    }
    foreach ($part in $parts) {
        $n = 0
        if (-not [int]::TryParse($part, [ref]$n)) {
            return $false
        }
        if ($n -lt 0 -or $n -gt 255) {
            return $false
        }
    }
    return $true
}

function Expand-Values([string[]] $Values) {
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($value in @($Values)) {
        if (-not $value) {
            continue
        }
        foreach ($part in ("$value" -split ",")) {
            $part = $part.Trim()
            if ($part) {
                [void]$list.Add($part)
            }
        }
    }
    Write-Output -NoEnumerate $list
}

$ok = $true
try {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Log "Нужен PowerShell от администратора."
        $ok = $false
    }

    $addresses = Expand-Values $ListenAddress
    $ports = Expand-Values $Port
    if ($addresses.Count -eq 0) {
        Write-Log "Не задан адрес, на котором слушать."
        $ok = $false
    }
    if ($ports.Count -eq 0) {
        Write-Log "Не задан порт."
        $ok = $false
    }

    if ($ok -and -not $ConnectAddress) {
        $raw = & wsl.exe -e ip -4 -o addr show eth0 2>&1 | Out-String
        $raw = $raw -replace [char]0, ""
        if ($raw -match "inet\s+(\d+\.\d+\.\d+\.\d+)") {
            $ConnectAddress = $Matches[1]
        } else {
            Write-Log "Не удалось прочитать IPv4 eth0. Запустите WSL и повторите. Вывод: $($raw.Trim())"
            $ok = $false
        }
    }

    if ($ok -and $ConnectAddress -eq "127.0.0.1") {
        Write-Log "Адрес 127.0.0.1 не подходит: portproxy попадает в Windows, а не в WSL. Нужен IPv4 eth0."
        $ok = $false
    }
    if ($ok -and -not (Test-IPv4 $ConnectAddress)) {
        Write-Log "Странный адрес WSL: $ConnectAddress"
        $ok = $false
    }

    if ($ok) {
        $svc = Get-Service -Name iphlpsvc -ErrorAction SilentlyContinue
        if (-not $svc) {
            Write-Log "Служба iphlpsvc не найдена. Без неё portproxy не работает."
            $ok = $false
        } else {
            try {
                if ($svc.StartType -eq "Disabled") {
                    Set-Service -Name iphlpsvc -StartupType Manual -ErrorAction Stop
                }
                if ((Get-Service -Name iphlpsvc).Status -ne "Running") {
                    Start-Service -Name iphlpsvc -ErrorAction Stop
                }
            } catch {
                Write-Log "Служба iphlpsvc не запустилась: $($_.Exception.Message)"
                $ok = $false
            }
        }
    }

    $knowAddresses = $false
    $assigned = @()
    if ($ok) {
        try {
            $assigned = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | ForEach-Object { $_.IPAddress })
            $knowAddresses = $true
        } catch {
            Write-Log "Не удалось прочитать адреса адаптеров, пишу portproxy без этой проверки."
        }
    }

    $written = 0
    if ($ok) {
        for ($i = 0; $i -lt $addresses.Count; $i++) {
            $addr = $addresses[$i]
            if (-not (Test-IPv4 $addr)) {
                Write-Log "Странный адрес прослушивания: $addr"
                $ok = $false
                continue
            }
            if ($knowAddresses -and ($addr -notin $assigned)) {
                Write-Log "Адреса $addr на машине нет, запись пропущена. Туннель или адаптер выключен. Сейчас есть: $($assigned -join ', ')"
                continue
            }
            for ($j = 0; $j -lt $ports.Count; $j++) {
                $p = $ports[$j]
                $n = 0
                if (-not [int]::TryParse($p, [ref]$n) -or $n -lt 1 -or $n -gt 65535) {
                    Write-Log "Порт не число: $p"
                    $ok = $false
                    continue
                }
                & cmd.exe /c "netsh interface portproxy delete v4tov4 listenaddress=$addr listenport=$n >nul 2>&1" | Out-Null
                $addOut = & cmd.exe /c "netsh interface portproxy add v4tov4 listenaddress=$addr listenport=$n connectaddress=$ConnectAddress connectport=$n 2>&1"
                if ($LASTEXITCODE -ne 0) {
                    $addText = "$addOut".Trim()
                    Write-Log "portproxy ${addr}:${n} -> ${ConnectAddress}:${n} не записался. $addText"
                    $ok = $false
                    continue
                }
                Write-Log "${addr}:${n} -> ${ConnectAddress}:${n}"
                $written++
                $ruleName = "demo-vllm $addr $n"
                try {
                    $existing = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
                    if (-not $existing) {
                        New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort $n -ErrorAction Stop | Out-Null
                    }
                } catch {
                    Write-Log "Правило брандмауэра ${addr}:${n} не создалось: $($_.Exception.Message)"
                    $ok = $false
                }
            }
        }
        if ($written -eq 0) {
            Write-Log "Ни одной записи portproxy не добавлено."
            $ok = $false
        }
        $show = & netsh interface portproxy show v4tov4 | Out-String
        Write-Log $show.TrimEnd()
    }
} catch {
    Write-Log $_.Exception.Message
    $ok = $false
} finally {
    Save-Log
    if ($LogFile) {
        try {
            $code = "1"
            if ($ok) { $code = "0" }
            $utf8 = New-Object System.Text.UTF8Encoding $false
            [System.IO.File]::WriteAllText("$LogFile.exit", $code, $utf8)
        } catch {
            Write-Host $_.Exception.Message
        }
    }
}

if (-not $ok) {
    exit 1
}
exit 0
