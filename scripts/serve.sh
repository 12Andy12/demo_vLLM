#!/usr/bin/env bash
# Запускает OpenAI-совместимый сервер. Процесс на переднем плане, лог — в этот терминал.

set -euo pipefail
source "$(dirname "$0")/common.sh"

load_env
require_linux
require_gpu
require_api_key
resolve_paths

[[ -x "$VENV_DIR/bin/vllm" ]] || die "Нет $VENV_DIR/bin/vllm. Сначала: bash scripts/install.sh"

args=(
  serve "$VLLM_MODEL"
  --served-model-name "$VLLM_SERVED_MODEL_NAME"
  --host "$VLLM_HOST"
  --port "$VLLM_PORT"
  --max-model-len "$VLLM_MAX_MODEL_LEN"
  --max-num-seqs "$VLLM_MAX_NUM_SEQS"
  --gpu-memory-utilization "$VLLM_GPU_MEMORY_UTILIZATION"
  --api-key "$VLLM_API_KEY"
  --enable-prefix-caching
  --enable-auto-tool-choice
  --tool-call-parser "$VLLM_TOOL_CALL_PARSER"
)

if [[ -n "${VLLM_QUANTIZATION:-}" ]]; then
  args+=(--quantization "$VLLM_QUANTIZATION")
fi
if [[ "$VLLM_ENFORCE_EAGER" == "1" ]]; then
  args+=(--enforce-eager)
fi

if ! bash "$ROOT/scripts/expose-wsl.sh" "$VLLM_PORT"; then
  printf 'Проброс %s на Windows не записался. В WSL сервис слушает, с LAN и WireGuard — нет.\n' "$VLLM_PORT" >&2
fi

printf 'Слушаю %s:%s, имя модели для клиента: %s\n' "$VLLM_HOST" "$VLLM_PORT" "$VLLM_SERVED_MODEL_NAME"
printf 'Проверка из этого WSL: bash scripts/check.sh\n'

export HF_HOME HF_HUB_CACHE
exec "$VENV_DIR/bin/vllm" "${args[@]}"
