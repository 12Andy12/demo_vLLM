#!/usr/bin/env bash
# Ставит закреплённую сборку vLLM в окружение на диске Linux и скачивает модель.

set -euo pipefail
source "$(dirname "$0")/common.sh"

load_env
require_linux
require_gpu
require_cuda_driver
require_uv
resolve_paths

memory_mib="$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -n 1 | tr -d '[:space:]')"
gpu_name="$(nvidia-smi --query-gpu=name --format=csv,noheader | head -n 1)"
printf 'GPU: %s, %s МиБ\n' "$gpu_name" "$memory_mib"
if (( memory_mib < 7500 )); then
  printf 'На карте меньше 8 ГБ. Оставьте модель 3B AWQ и окно %s.\n' "$VLLM_MAX_MODEL_LEN"
fi

printf 'Окружение: %s\nКэш весов: %s\n' "$VENV_DIR" "$HF_HOME"

uv venv "$VENV_DIR" --python "$PYTHON_VERSION" --seed --managed-python --clear
uv pip install --python "$VENV_DIR/bin/python" "vllm==${VLLM_VERSION}" \
  --extra-index-url "https://wheels.vllm.ai/${VLLM_VERSION}/${CUDA_VARIANT}" \
  --torch-backend="${CUDA_VARIANT}"

if "$VENV_DIR/bin/vllm" download-kernels --help >/dev/null 2>&1; then
  "$VENV_DIR/bin/vllm" download-kernels
else
  printf 'Сборка %s без команды download-kernels, шаг пропущен.\n' "$VLLM_VERSION"
fi

HF_HOME="$HF_HOME" HF_HUB_CACHE="$HF_HUB_CACHE" \
  "$VENV_DIR/bin/python" -c 'import os; from huggingface_hub import snapshot_download; snapshot_download(os.environ["VLLM_MODEL"])'

printf 'Нода собрана. Дальше: bash scripts/serve.sh\n'
