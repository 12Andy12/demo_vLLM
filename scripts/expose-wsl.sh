#!/usr/bin/env bash
# Переписывает portproxy Windows на текущий IPv4 eth0.
# Адрес вида 172.x.x.x меняется после каждого старта WSL.
# portproxy на 127.0.0.1 до процесса в WSL не доходит.
# Запуск из WSL: bash scripts/expose-wsl.sh 8011
# Несколько портов: bash scripts/expose-wsl.sh 8010 8011

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

run_expose() {
  local out status raw
  raw="$(mktemp)"
  # Список с && / || не обрывает set -e, код выхода сохраняется.
  # Из WSL PowerShell пишет UTF-16: нули есть у латиницы, у кириллицы их нет.
  "$@" >"$raw" 2>&1 && status=0 || status=$?
  if [[ -s "$raw" ]] && LC_ALL=C grep -q $'\x00' "$raw"; then
    out="$(iconv -f UTF-16LE -t UTF-8 "$raw" 2>/dev/null || tr -d '\000' < "$raw")"
  else
    out="$(cat "$raw")"
  fi
  rm -f "$raw"
  out="${out//$'\r'/}"
  out="${out#$'\ufeff'}"
  [[ -z "$out" ]] || printf '%s\n' "$out"
  return "$status"
}

if ! command -v powershell.exe >/dev/null 2>&1; then
  printf 'powershell.exe недоступен, проброс Windows пропущен.\n'
  exit 0
fi

if [[ $# -lt 1 ]]; then
  die "Укажите порты: bash scripts/expose-wsl.sh 8011"
fi

ports_csv="$(IFS=,; printf '%s' "$*")"
[[ "$ports_csv" =~ ^[0-9]+(,[0-9]+)*$ ]] || die "Порты должны быть числами: $ports_csv"

listen="192.168.1.6,10.10.0.2"
if [[ -n "${EXPOSE_LISTEN+x}" ]]; then
  listen="${EXPOSE_LISTEN//[[:space:]]/}"
fi

env_file="$ROOT/.env"
if [[ -f "$env_file" ]] && grep -q '^EXPOSE_LISTEN=' <(sed 's/\r$//' "$env_file"); then
  listen="$(sed 's/\r$//' "$env_file" | awk -F= '$1=="EXPOSE_LISTEN" { print substr($0, index($0, $2)); exit }')"
  listen="${listen//[[:space:]]/}"
fi

if [[ -z "$listen" ]]; then
  printf 'EXPOSE_LISTEN пуст, проброс Windows пропущен.\n'
  exit 0
fi

[[ "$listen" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(,([0-9]{1,3}\.){3}[0-9]{1,3})*$ ]] || die "EXPOSE_LISTEN должен быть списком IPv4 через запятую, сейчас: $listen"

wsl_ip="$(ip -4 -o addr show eth0 2>/dev/null | awk '{ print $4; exit }' | cut -d/ -f1 | tr -d '\r' || true)"
if [[ -z "$wsl_ip" ]]; then
  wsl_ip="$(hostname -I 2>/dev/null | awk '{ print $1; exit }' | tr -d '\r' || true)"
fi
[[ "$wsl_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || die "Не вижу IPv4 eth0."
[[ "$wsl_ip" != "127.0.0.1" ]] || die "eth0 вернул 127.0.0.1. portproxy на этот адрес до WSL не доходит."

ps1="$(wslpath -w "$ROOT/scripts/windows/expose-port.ps1")"
case "$ps1" in
  *"'"*) die "Путь к expose-port.ps1 содержит апостроф: $ps1" ;;
esac

info="$(powershell.exe -NoProfile -Command '$ProgressPreference = "SilentlyContinue"; $a = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); Write-Output $a; Write-Output ([IO.Path]::GetTempPath())' | tr -d '\000')"
admin="$(printf '%s\n' "$info" | awk 'NF { print; exit }' | tr -cd '[:alpha:]' | tr '[:upper:]' '[:lower:]')"
win_temp="$(printf '%s\n' "$info" | awk 'NF { line = $0 } END { print line }')"
win_temp="${win_temp//$'\r'/}"
win_temp="${win_temp#$'\ufeff'}"
win_temp="${win_temp#"${win_temp%%[![:space:]]*}"}"
win_temp="${win_temp%"${win_temp##*[![:space:]]}"}"
[[ -n "$win_temp" ]] || die "Не вижу каталог TEMP Windows."

# Windows PowerShell -File не принимает один и тот же параметр дважды.
# Несколько адресов и портов — одно значение через запятую.
child_args=(
  -NoProfile
  -ExecutionPolicy
  Bypass
  -File "$ps1"
  -ConnectAddress "$wsl_ip"
  -ListenAddress "$listen"
  -Port "$ports_csv"
)

printf 'Проброс на %s, порты %s, WSL %s.\n' "$listen" "$ports_csv" "$wsl_ip" >&2

if [[ "$admin" == "true" ]]; then
  run_expose powershell.exe "${child_args[@]}" && status=0 || status=$?
  exit "$status"
fi

printf 'Windows спросит права администратора — это запись portproxy.\n' >&2

temp_linux="$(wslpath -u "$win_temp")"
parent_linux="${temp_linux%/}/expose-wsl-parent-$$.ps1"
log_linux="${temp_linux%/}/expose-wsl-$$.log"
parent_win="$(wslpath -w "$parent_linux")"
log_win="$(wslpath -w "$log_linux")"
case "$log_win" in
  *"'"*) die "Путь журнала содержит апостроф: $log_win" ;;
esac

cleanup() {
  rm -f "$parent_linux" "$log_linux" "${log_linux}.exit"
}
trap cleanup EXIT

ps_args=(
  -NoProfile
  -ExecutionPolicy
  Bypass
  -File
  "$ps1"
  -ConnectAddress
  "$wsl_ip"
  -ListenAddress
  "$listen"
  -Port
  "$ports_csv"
  -LogFile
  "$log_win"
)

cmd=""
for item in "${ps_args[@]}"; do
  cmd+="\"${item}\" "
done
cmd="${cmd% }"

# ProcessStartInfo передаёт строку как есть. Start-Process -ArgumentList на Windows
# PowerShell 5.1 режет её по пробелам и запятым.
cat > "$parent_linux" <<EOF
\$ErrorActionPreference = 'Stop'
\$arg = '${cmd}'
try {
  \$psi = New-Object System.Diagnostics.ProcessStartInfo
  \$psi.FileName = 'powershell.exe'
  \$psi.Arguments = \$arg
  \$psi.Verb = 'runas'
  \$psi.UseShellExecute = \$true
  \$p = [System.Diagnostics.Process]::Start(\$psi)
  if (-not \$p) { exit 1 }
  \$p.WaitForExit()
  exit \$p.ExitCode
} catch {
  [Console]::Error.WriteLine(\$_.Exception.Message)
  exit 1
}
EOF

run_expose powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$parent_win" && status=0 || status=$?
if [[ -f "${log_linux}.exit" ]]; then
  status="$(tr -d '[:space:]' < "${log_linux}.exit")"
fi
if [[ -f "$log_linux" ]]; then
  cat "$log_linux"
  printf '\n'
fi
exit "$status"
