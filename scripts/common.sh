#!/usr/bin/env bash
# Общие проверки ноды. Подключается через source, сама ничего не запускает.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

load_env() {
  local env_file="$ROOT/.env"
  [[ -f "$env_file" ]] || die "Нет $env_file. Скопируйте .env.example в .env и задайте VLLM_API_KEY."
  set -a
  # shellcheck disable=SC1090
  source <(sed 's/\r$//' "$env_file")
  set +a

  : "${VLLM_VERSION:?Задайте VLLM_VERSION в .env}"
  : "${CUDA_VARIANT:?Задайте CUDA_VARIANT в .env}"
  : "${PYTHON_VERSION:?Задайте PYTHON_VERSION в .env}"
  : "${VLLM_MODEL:?Задайте VLLM_MODEL в .env}"
  : "${VLLM_SERVED_MODEL_NAME:?Задайте VLLM_SERVED_MODEL_NAME в .env}"
  : "${VLLM_TOOL_CALL_PARSER:?Задайте VLLM_TOOL_CALL_PARSER в .env}"
  : "${VLLM_HOST:?Задайте VLLM_HOST в .env}"
  : "${VLLM_PORT:?Задайте VLLM_PORT в .env}"
  : "${VLLM_MAX_MODEL_LEN:?Задайте VLLM_MAX_MODEL_LEN в .env}"
  : "${VLLM_MAX_NUM_SEQS:?Задайте VLLM_MAX_NUM_SEQS в .env}"
  : "${VLLM_GPU_MEMORY_UTILIZATION:?Задайте VLLM_GPU_MEMORY_UTILIZATION в .env}"
  : "${VLLM_ENFORCE_EAGER:?Задайте VLLM_ENFORCE_EAGER в .env}"
}

require_linux() {
  [[ "$(uname -s)" == "Linux" ]] || die "Запускайте скрипты в WSL или Linux. Из PowerShell vLLM не ставится."
}

require_gpu() {
  if ! command -v nvidia-smi >/dev/null 2>&1 || ! nvidia-smi >/dev/null 2>&1; then
    die "nvidia-smi не видит GPU. Поставьте свежий драйвер NVIDIA в Windows и выполните wsl --shutdown. Драйвер внутрь WSL ставить не нужно."
  fi
}

require_cuda_driver() {
  local header major minor code need_major need_minor
  header="$(nvidia-smi)"
  if [[ ! "$header" =~ CUDA( UMD)?\ Version:\ ([0-9]+)\.([0-9]+) ]]; then
    die "Не удалось прочитать версию CUDA из nvidia-smi."
  fi
  major="${BASH_REMATCH[2]}"
  minor="${BASH_REMATCH[3]}"
  [[ "$CUDA_VARIANT" =~ ^cu[0-9]+$ ]] || die "CUDA_VARIANT должен быть вида cu130, сейчас: $CUDA_VARIANT"
  code="${CUDA_VARIANT#cu}"
  need_major=$((10#$code / 10))
  need_minor=$((10#$code % 10))
  if (( major < need_major || (major == need_major && minor < need_minor) )); then
    die "Драйвер Windows поддерживает только CUDA ${major}.${minor}, сборке ${VLLM_VERSION} нужна ${CUDA_VARIANT}. Обновите драйвер NVIDIA в Windows и выполните wsl --shutdown. Драйвер внутрь WSL ставить не нужно."
  fi
}

require_api_key() {
  [[ -n "${VLLM_API_KEY:-}" && "$VLLM_API_KEY" != "change-me" ]] || die "Задайте свой VLLM_API_KEY в .env. Значение change-me сервер не примет."
}

require_uv() {
  command -v uv >/dev/null 2>&1 || die "Нет uv. В WSL: curl -LsSf https://astral.sh/uv/install.sh | sh   затем откройте терминал заново."
}

resolve_paths() {
  if [[ -z "${VENV_DIR:-}" ]]; then
    case "$ROOT" in
      /mnt/*) VENV_DIR="${HOME}/.local/share/demo-vllm/venv" ;;
      *) VENV_DIR="${ROOT}/.venv" ;;
    esac
  fi
  if [[ -z "${HF_HOME:-}" ]]; then
    case "$ROOT" in
      /mnt/*) HF_HOME="${HOME}/.cache/huggingface" ;;
      *) HF_HOME="${ROOT}/.cache/huggingface" ;;
    esac
  fi
  case "$VENV_DIR" in
    /mnt/*) die "VENV_DIR на /mnt ломает окружение. Очистите VENV_DIR в .env: скрипт положит его в домашний каталог Linux." ;;
  esac
  case "$HF_HOME" in
    /mnt/*) die "HF_HOME на /mnt будет качать веса на диск Windows. Очистите HF_HOME в .env." ;;
  esac
  export VENV_DIR HF_HOME
  export HF_HUB_CACHE="${HF_HOME}/hub"
  mkdir -p "$(dirname "$VENV_DIR")" "$HF_HUB_CACHE"
}

base_url() {
  printf 'http://127.0.0.1:%s' "$VLLM_PORT"
}
