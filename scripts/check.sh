#!/usr/bin/env bash
# Проверяет уже запущенную ноду: список моделей, короткий ответ и вызов инструмента.

set -euo pipefail
source "$(dirname "$0")/common.sh"

load_env
require_linux
require_api_key
resolve_paths

[[ -x "$VENV_DIR/bin/python" ]] || die "Нет окружения $VENV_DIR. Сначала: bash scripts/install.sh"
command -v curl >/dev/null 2>&1 || die "Нет curl. В Ubuntu: sudo apt install curl"

url="$(base_url)"
workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

request() {
  local path="$1"
  local body="${2:-}"
  local output="$workdir/body.json"
  local code status
  set +e
  if [[ -n "$body" ]]; then
    code="$(
      curl -sS -m 180 -o "$output" -w '%{http_code}' \
        -H "Authorization: Bearer ${VLLM_API_KEY}" \
        -H "Content-Type: application/json" \
        -d "$body" \
        "${url}${path}"
    )"
  else
    code="$(
      curl -sS -m 30 -o "$output" -w '%{http_code}' \
        -H "Authorization: Bearer ${VLLM_API_KEY}" \
        "${url}${path}"
    )"
  fi
  status=$?
  set -e
  if (( status != 0 )); then
    die "Нет ответа от ${url}${path}. Сначала в другом окне: bash scripts/serve.sh"
  fi
  if [[ "$code" != "200" ]]; then
    printf 'Запрос %s вернул %s\n' "$path" "$code" >&2
    cat "$output" >&2 || true
    printf '\n' >&2
    exit 1
  fi
  cp "$output" "$3"
}

health="$(curl -sS -m 10 -o "$workdir/health.txt" -w '%{http_code}' "${url}/health" || true)"
[[ "$health" == "200" ]] || die "Нода не отвечает на ${url}/health (код ${health}). Сначала bash scripts/serve.sh"

request /v1/models "" "$workdir/models.json"
VLLM_SERVED_MODEL_NAME="$VLLM_SERVED_MODEL_NAME" \
  "$VENV_DIR/bin/python" - "$workdir/models.json" <<'PY'
import json, os, sys
payload = json.load(open(sys.argv[1], encoding="utf-8"))
name = os.environ["VLLM_SERVED_MODEL_NAME"]
ids = [item.get("id") for item in payload.get("data", [])]
if name not in ids:
    raise SystemExit(f"в /v1/models нет {name}, сервер отдал {ids}")
print(f"модель {name} на месте")
PY

request /v1/chat/completions "$(cat <<JSON
{"model":"${VLLM_SERVED_MODEL_NAME}","messages":[{"role":"user","content":"Ответь одним словом: да"}],"max_tokens":16,"temperature":0}
JSON
)" "$workdir/chat.json"
"$VENV_DIR/bin/python" - "$workdir/chat.json" <<'PY'
import json, sys
message = json.load(open(sys.argv[1], encoding="utf-8"))["choices"][0]["message"]
text = (message.get("content") or "").strip()
if not text:
    raise SystemExit("чат ответил пустым сообщением")
print(f"чат: {text}")
PY

request /v1/chat/completions "$(cat <<JSON
{"model":"${VLLM_SERVED_MODEL_NAME}","messages":[{"role":"user","content":"Который час?"}],"tools":[{"type":"function","function":{"name":"get_time","description":"Текущее время","parameters":{"type":"object","properties":{}}}}],"tool_choice":{"type":"function","function":{"name":"get_time"}},"max_tokens":64,"temperature":0}
JSON
)" "$workdir/tool.json"
"$VENV_DIR/bin/python" - "$workdir/tool.json" <<'PY'
import json, sys
message = json.load(open(sys.argv[1], encoding="utf-8"))["choices"][0]["message"]
calls = message.get("tool_calls") or []
if not calls:
    raise SystemExit("в ответе нет tool_calls, парсер инструментов не сработал")
print(f"инструмент: {calls[0]['function']['name']}")
PY

printf 'Нода отвечает.\n'
