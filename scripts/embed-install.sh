#!/usr/bin/env bash
# Ставит FastEmbed в отдельное окружение. Окружение vLLM не трогает: у них разные колёса.

set -euo pipefail
source "$(dirname "$0")/common.sh"

load_env
require_linux
require_uv
require_api_key
resolve_paths

if [[ -z "${EMBED_VENV_DIR:-}" ]]; then
  case "$ROOT" in
    /mnt/*) EMBED_VENV_DIR="${HOME}/.local/share/demo-vllm/embed-venv" ;;
    *) EMBED_VENV_DIR="${ROOT}/.embed-venv" ;;
  esac
fi
case "$EMBED_VENV_DIR" in
  /mnt/*) die "EMBED_VENV_DIR на /mnt ломает окружение. Очистите его в .env." ;;
esac

# 3.12: колёса onnxruntime для CPU стабильнее, чем на 3.13. Это не интерпретатор vLLM.
uv venv --clear --python 3.12 --seed "$EMBED_VENV_DIR"
uv pip install --python "$EMBED_VENV_DIR/bin/python" \
  "fastembed>=0.6.0" \
  "fastapi>=0.115.0" \
  "uvicorn>=0.34.0" \
  "pydantic>=2.0"

printf 'Окружение эмбеддингов: %s\n' "$EMBED_VENV_DIR"
printf 'Дальше: bash scripts/embed-serve.sh\n'
