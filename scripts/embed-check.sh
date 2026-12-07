#!/usr/bin/env bash
# Проверяет, что CPU-сервис эмбеддингов жив и вектор имеет 384 числа.

set -euo pipefail
source "$(dirname "$0")/common.sh"

load_env
require_linux
require_api_key

EMBED_PORT="${EMBED_PORT:-8011}"
EMBED_MODEL="${EMBED_MODEL:-intfloat/multilingual-e5-small}"
base="http://127.0.0.1:${EMBED_PORT}"

curl --fail --silent "$base/health" | grep -q 'ok' || die "Сервис эмбеддингов не ответил на /health. Запущен ли embed-serve.sh?"

payload="$(curl --fail --silent \
  -H "Authorization: Bearer ${VLLM_API_KEY}" \
  -H "Content-Type: application/json" \
  -d "{\"input\":[\"query: привет\"],\"model\":\"${EMBED_MODEL}\"}" \
  "$base/embeddings")"

python3 - <<'PY' "$payload"
import json, sys
body = json.loads(sys.argv[1])
vector = body["data"][0]["embedding"]
if len(vector) != 384:
    raise SystemExit(f"ожидалось 384 числа, пришло {len(vector)}")
print("ok", len(vector))
PY
