#!/usr/bin/env bash
set -euo pipefail

# ── Security: refuse to run as root ──────────────────────────────────
if [[ "$(id -u)" -eq 0 ]]; then
  echo "Error: refusing to run as root." >&2
  exit 1
fi

# ── Resolve paths ────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/config.yaml"

if [[ ! -f "${CONFIG_FILE}" ]]; then
  echo "Error: config.yaml not found at ${CONFIG_FILE}" >&2
  exit 1
fi

# ── Parse config via lightweight shell parsing ───────────────────────
# Reads simple YAML key: value pairs. For nested keys we grep specific patterns.
cfg_get() {
  local key="$1"
  grep -E "^${key}:" "${CONFIG_FILE}" | head -1 | sed 's/^[^:]*:[[:space:]]*//' | sed 's/^"//' | sed 's/"$//' | sed "s/^'//" | sed "s/'$//"
}

cfg_get_nested() {
  local section="$1" key="$2"
  awk "/^${section}:/{found=1; next} /^[^ ]/{found=0} found && /^  ${key}:/{print}" "${CONFIG_FILE}" \
    | head -1 | sed 's/^[^:]*:[[:space:]]*//' | sed 's/^"//' | sed 's/"$//' | sed "s/^'//" | sed "s/'$//"
}

cfg_get_model_hf() {
  local model="$1"
  awk "/^  ${model}:/{found=1; next} /^  [^ ]/{found=0} found && /hf_repo:/{print}" "${CONFIG_FILE}" \
    | head -1 | sed 's/^[^:]*:[[:space:]]*//' | sed 's/^"//' | sed 's/"$//' | sed "s/^'//" | sed "s/'$//"
}

cfg_get_extra_args() {
  awk '/^  extra_args:/{found=1; next} /^  [^ ]/{found=0} found && /^    - /{gsub(/^    - /, ""); gsub(/"/, ""); print}' "${CONFIG_FILE}"
}

# ── Load configuration ───────────────────────────────────────────────
LLAMA_SERVER="$(cfg_get llama_server_path)"
DEFAULT_MODEL="$(cfg_get default_model)"
SERVER_HOST="$(cfg_get_nested server host)"
SERVER_PORT="$(cfg_get_nested server port)"
CTX_SIZE="$(cfg_get_nested server ctx_size)"
STATE_DIR="$(cfg_get state_dir)"
STATE_DIR="${STATE_DIR/#\~/$HOME}"

SYSTEM_PROMPT_FILE="$(cfg_get system_prompt_file)"
if [[ "${SYSTEM_PROMPT_FILE}" != /* ]]; then
  SYSTEM_PROMPT_FILE="${SCRIPT_DIR}/${SYSTEM_PROMPT_FILE}"
fi

PID_FILE="${STATE_DIR}/server.pid"
LOG_FILE="${STATE_DIR}/server.log"
API_KEY_FILE="${STATE_DIR}/api.key"

# ── Security: validate config file permissions ──────────────────────
validate_config() {
  local perms
  perms="$(stat -f '%Lp' "${CONFIG_FILE}")"
  local owner
  owner="$(stat -f '%Su' "${CONFIG_FILE}")"
  if [[ "${owner}" != "$(whoami)" ]]; then
    echo "Error: config.yaml is owned by ${owner}, expected $(whoami)" >&2
    exit 1
  fi
  # Warn if world-readable
  if [[ "${perms}" =~ [0-9][0-9][4-7]$ ]]; then
    echo "Warning: config.yaml is world-readable (${perms}). Consider: chmod 600 ${CONFIG_FILE}" >&2
  fi
}

validate_config

mkdir -p "${STATE_DIR}"

# ── Security: enforce localhost binding ──────────────────────────────
if [[ "${SERVER_HOST}" != "127.0.0.1" && "${SERVER_HOST}" != "localhost" && "${SERVER_HOST}" != "::1" ]]; then
  echo "Error: server.host must be 127.0.0.1, localhost, or ::1 (got '${SERVER_HOST}')" >&2
  echo "Binding to non-loopback addresses is blocked for security." >&2
  exit 1
fi

# ── Security: validate llama-server binary ───────────────────────────
validate_binary() {
  if [[ ! -x "${LLAMA_SERVER}" ]]; then
    echo "Error: llama-server not found or not executable at ${LLAMA_SERVER}" >&2
    exit 1
  fi
}

# ── Security: generate API key if missing ────────────────────────────
ensure_api_key() {
  if [[ ! -f "${API_KEY_FILE}" ]]; then
    head -c 32 /dev/urandom | base64 | tr -d '/+=' | head -c 32 > "${API_KEY_FILE}"
    chmod 600 "${API_KEY_FILE}"
    echo "Generated API key at ${API_KEY_FILE}"
  fi
}

get_api_key() {
  cat "${API_KEY_FILE}"
}

# ── Server lifecycle ─────────────────────────────────────────────────
is_running() {
  if [[ -f "${PID_FILE}" ]]; then
    local pid
    pid="$(cat "${PID_FILE}")"
    if kill -0 "${pid}" 2>/dev/null; then
      return 0
    else
      rm -f "${PID_FILE}"
    fi
  fi
  return 1
}

server_start() {
  local model_name="${1:-${DEFAULT_MODEL}}"
  local hf_repo
  hf_repo="$(cfg_get_model_hf "${model_name}")"

  if [[ -z "${hf_repo}" ]]; then
    echo "Error: unknown model '${model_name}'. Available models:" >&2
    grep -E '^  [a-zA-Z]' "${CONFIG_FILE}" | grep -v 'host\|port\|ctx_size\|extra_args\|hf_repo' | sed 's/://' | sed 's/^  /  - /' >&2
    exit 1
  fi

  if is_running; then
    echo "Server already running (PID $(cat "${PID_FILE}"))"
    return 0
  fi

  validate_binary
  ensure_api_key

  local api_key
  api_key="$(get_api_key)"

  # Build argument array (no shell interpolation of config values)
  local -a args=(
    "--host" "${SERVER_HOST}"
    "--port" "${SERVER_PORT}"
    "--ctx-size" "${CTX_SIZE}"
    "-hf" "${hf_repo}"
    "--api-key" "${api_key}"
  )

  # Security: blocked flags that must not be set via extra_args
  local -a blocked_flags=("--slot-save-path" "--media-path" "--path")

  # Add extra args from config, filtering blocked flags
  while IFS= read -r arg; do
    [[ -z "${arg}" ]] && continue
    local is_blocked=false
    for blocked in "${blocked_flags[@]}"; do
      if [[ "${arg}" == "${blocked}" ]]; then
        echo "Warning: blocked flag '${arg}' in extra_args (skipped for security)" >&2
        is_blocked=true
        break
      fi
    done
    [[ "${is_blocked}" == "false" ]] && args+=("${arg}")
  done < <(cfg_get_extra_args)

  echo "Starting llama-server with model '${model_name}' (${hf_repo})..."
  echo "Listening on ${SERVER_HOST}:${SERVER_PORT}"
  echo "Log: ${LOG_FILE}"

  "${LLAMA_SERVER}" "${args[@]}" > "${LOG_FILE}" 2>&1 &
  local pid=$!
  echo "${pid}" > "${PID_FILE}"
  echo "Server started (PID ${pid})"

  # Store active model name for reference
  echo "${model_name}" > "${STATE_DIR}/active_model"
}

server_stop() {
  if ! is_running; then
    echo "Server is not running."
    return 0
  fi

  local pid
  pid="$(cat "${PID_FILE}")"

  # Security: validate PID belongs to llama-server before killing
  local proc_name
  proc_name="$(ps -p "${pid}" -o comm= 2>/dev/null || true)"
  if [[ "${proc_name}" != *"llama-server"* ]]; then
    echo "Warning: PID ${pid} does not appear to be llama-server (${proc_name}). Removing stale PID file." >&2
    rm -f "${PID_FILE}"
    return 1
  fi

  echo "Stopping server (PID ${pid})..."
  kill "${pid}" 2>/dev/null || true

  # Wait for graceful shutdown
  local i
  for i in $(seq 1 10); do
    if ! kill -0 "${pid}" 2>/dev/null; then
      break
    fi
    sleep 0.5
  done

  # Force kill if still running
  if kill -0 "${pid}" 2>/dev/null; then
    echo "Force killing..."
    kill -9 "${pid}" 2>/dev/null || true
  fi

  rm -f "${PID_FILE}"
  echo "Server stopped."
}

server_status() {
  if is_running; then
    local pid
    pid="$(cat "${PID_FILE}")"
    local model="unknown"
    [[ -f "${STATE_DIR}/active_model" ]] && model="$(cat "${STATE_DIR}/active_model")"
    echo "Server is running (PID ${pid}, model: ${model})"
    echo "Endpoint: http://${SERVER_HOST}:${SERVER_PORT}"

    # Check health
    local api_key
    api_key="$(get_api_key)"
    local health
    health="$(curl -sf --max-time 5 "http://${SERVER_HOST}:${SERVER_PORT}/health" \
      -H "Authorization: Bearer ${api_key}" 2>/dev/null || echo '{"status":"unreachable"}')"
    echo "Health: ${health}"
  else
    echo "Server is not running."
    return 1
  fi
}

server_ensure() {
  if is_running; then
    return 0
  fi
  server_start "${1:-${DEFAULT_MODEL}}"
}

server_restart() {
  server_stop
  server_start "${1:-${DEFAULT_MODEL}}"
}

# ── Wait for server readiness ────────────────────────────────────────
wait_ready() {
  local max_wait="${1:-120}"
  local api_key
  api_key="$(get_api_key)"

  echo -n "Waiting for server to be ready"
  local i
  for i in $(seq 1 "${max_wait}"); do
    local status
    status="$(curl -sf --max-time 2 "http://${SERVER_HOST}:${SERVER_PORT}/health" \
      -H "Authorization: Bearer ${api_key}" 2>/dev/null || true)"
    if echo "${status}" | grep -q '"status"[[:space:]]*:[[:space:]]*"ok"'; then
      echo " ready!"
      return 0
    fi
    echo -n "."
    sleep 1
  done

  echo " timeout after ${max_wait}s" >&2
  return 1
}

# ── Print connection info (for other scripts) ────────────────────────
print_env() {
  ensure_api_key
  echo "LLM_SERVER_HOST=${SERVER_HOST}"
  echo "LLM_SERVER_PORT=${SERVER_PORT}"
  echo "LLM_API_KEY=$(get_api_key)"
  echo "LLM_ENDPOINT=http://${SERVER_HOST}:${SERVER_PORT}"
}

# ── Main ─────────────────────────────────────────────────────────────
case "${1:-help}" in
  start)   server_start "${2:-}" ;;
  stop)    server_stop ;;
  restart) server_restart "${2:-}" ;;
  status)  server_status ;;
  ensure)  server_ensure "${2:-}" ;;
  wait)    wait_ready "${2:-120}" ;;
  env)     print_env ;;
  help|*)
    echo "Usage: $(basename "$0") {start|stop|restart|status|ensure|wait|env} [model_name]"
    echo ""
    echo "Commands:"
    echo "  start [model]   Start the server (default model: ${DEFAULT_MODEL})"
    echo "  stop            Stop the server"
    echo "  restart [model] Restart with optional model change"
    echo "  status          Show server status and health"
    echo "  ensure [model]  Start only if not already running"
    echo "  wait [seconds]  Wait for server readiness (default: 120s)"
    echo "  env             Print connection env vars for other scripts"
    echo ""
    echo "Available models:"
    grep -E '^  [a-zA-Z]' "${CONFIG_FILE}" | grep -v 'host\|port\|ctx_size\|extra_args\|hf_repo' | sed 's/://' | sed 's/^  /  - /'
    ;;
esac
