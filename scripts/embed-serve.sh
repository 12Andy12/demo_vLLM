#!/usr/bin/env bash
# Слушает эмбеддинги на CPU. CUDA_VISIBLE_DEVICES пустой, чтобы не занять память vLLM.

set -euo pipefail
source "$(dirname "$0")/common.sh"

load_env
require_linux
require_api_key
resolve_paths

EMBED_HOST="${EMBED_HOST:-0.0.0.0}"
EMBED_PORT="${EMBED_PORT:-8011}"
EMBED_MODEL="${EMBED_MODEL:-intfloat/multilingual-e5-small}"
EMBED_MODEL_FILE="${EMBED_MODEL_FILE:-onnx/model_O4.onnx}"

if [[ -z "${EMBED_VENV_DIR:-}" ]]; then
  case "$ROOT" in
    /mnt/*) EMBED_VENV_DIR="${HOME}/.local/share/demo-vllm/embed-venv" ;;
    *) EMBED_VENV_DIR="${ROOT}/.embed-venv" ;;
  esac
fi

[[ -x "$EMBED_VENV_DIR/bin/python" ]] || die "Нет $EMBED_VENV_DIR. Сначала: bash scripts/embed-install.sh"

export EMBED_MODEL EMBED_MODEL_FILE VLLM_API_KEY HF_HOME
export CUDA_VISIBLE_DEVICES=""

if ! bash "$ROOT/scripts/expose-wsl.sh" "$EMBED_PORT"; then
  printf 'Проброс %s на Windows не записался. В WSL сервис слушает, с LAN и WireGuard — нет.\n' "$EMBED_PORT" >&2
fi

printf 'Эмбеддинги %s на CPU, %s:%s\n' "$EMBED_MODEL" "$EMBED_HOST" "$EMBED_PORT"
printf 'Проверка из этого WSL: bash scripts/embed-check.sh\n'

exec "$EMBED_VENV_DIR/bin/python" -m uvicorn embed_server:app \
  --app-dir "$ROOT/scripts" \
  --host "$EMBED_HOST" \
  --port "$EMBED_PORT"
