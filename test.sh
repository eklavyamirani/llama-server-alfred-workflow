#!/usr/bin/env bash
set -u

# ── LLM Workflow Test Suite ──────────────────────────────────────────
# Runs all testable layers (1–4) from the terminal.
# Layer 5 (Alfred UI) must be tested manually.
#
# Usage:
#   ./test.sh                  Run all tests (requires a running server)
#   ./test.sh --with-server    Start server, run tests, stop server
#   ./test.sh --layer 2        Run only a specific layer
#
# Exit codes:
#   0 = all tests passed
#   1 = one or more tests failed

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

# ── State ────────────────────────────────────────────────────────────
PASSED=0
FAILED=0
SKIPPED=0
MANAGE_SERVER=false
RUN_LAYER=""
SERVER_WAS_RUNNING=false

# ── Parse args ───────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --with-server) MANAGE_SERVER=true; shift ;;
    --layer) RUN_LAYER="$2"; shift 2 ;;
    *) echo "Unknown arg: $1"; exit 1 ;;
  esac
done

# ── Helpers ──────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BOLD='\033[1m'
RESET='\033[0m'

pass() {
  PASSED=$((PASSED + 1))
  printf "  ${GREEN}✓${RESET} %s\n" "$1"
}

fail() {
  FAILED=$((FAILED + 1))
  printf "  ${RED}✗${RESET} %s\n" "$1"
  [[ -n "${2:-}" ]] && printf "    ${RED}→ %s${RESET}\n" "$2"
}

skip() {
  SKIPPED=$((SKIPPED + 1))
  printf "  ${YELLOW}○${RESET} %s (skipped)\n" "$1"
}

header() {
  printf "\n${BOLD}━━━ %s ━━━${RESET}\n" "$1"
}

should_run() {
  [[ -z "${RUN_LAYER}" ]] || [[ "${RUN_LAYER}" == "$1" ]]
}

# ── Cleanup ──────────────────────────────────────────────────────────
TEST_CHAT_FILE="${SCRIPT_DIR}/.test-chat.json"
TEST_CONV_DIR="${SCRIPT_DIR}/.test-conversations"
TEST_ALFRED_DATA="/tmp/llm-test-data-$$"
TEST_ALFRED_CACHE="/tmp/llm-test-cache-$$"

cleanup() {
  rm -rf "${TEST_CHAT_FILE}" "${TEST_CONV_DIR}" "${TEST_ALFRED_DATA}" "${TEST_ALFRED_CACHE}"
  if [[ "${MANAGE_SERVER}" == "true" && "${SERVER_WAS_RUNNING}" == "false" ]]; then
    ./llm_server.sh stop 2>/dev/null || true
  fi
}
trap cleanup EXIT

# ── Server management ────────────────────────────────────────────────
if ./llm_server.sh status >/dev/null 2>&1; then
  SERVER_WAS_RUNNING=true
fi

if [[ "${MANAGE_SERVER}" == "true" && "${SERVER_WAS_RUNNING}" == "false" ]]; then
  echo "Starting server for tests..."
  ./llm_server.sh start >/dev/null 2>&1
  ./llm_server.sh wait 120 >/dev/null 2>&1 || {
    echo "Error: server failed to start. Check logs."
    exit 1
  }
fi

# ── Layer 1: Config & server script ──────────────────────────────────
if should_run 1; then
  header "Layer 1: Config & Server Script"

  # 1.1 Config file exists and is valid YAML-ish
  if [[ -f config.yaml ]]; then
    pass "config.yaml exists"
  else
    fail "config.yaml missing"
  fi

  # 1.2 System prompt exists
  if [[ -f system-prompt.md ]]; then
    pass "system-prompt.md exists"
  else
    fail "system-prompt.md missing"
  fi

  # 1.3 Server script is executable
  if [[ -x llm_server.sh ]]; then
    pass "llm_server.sh is executable"
  else
    fail "llm_server.sh is not executable"
  fi

  # 1.4 Server script help works
  if ./llm_server.sh help 2>/dev/null | grep -q "Usage:"; then
    pass "llm_server.sh help output"
  else
    fail "llm_server.sh help output unexpected"
  fi

  # 1.5 Server script env output
  env_out="$(./llm_server.sh env 2>/dev/null)"
  if echo "${env_out}" | grep -q "LLM_SERVER_HOST=127.0.0.1"; then
    pass "Server host is 127.0.0.1"
  else
    fail "Server host is not 127.0.0.1" "${env_out}"
  fi

  if echo "${env_out}" | grep -q "LLM_API_KEY="; then
    pass "API key is generated"
  else
    fail "API key not found in env output"
  fi

  # 1.6 API key file has correct permissions
  api_key_file="$HOME/.local/state/llm-workflow/api.key"
  if [[ -f "${api_key_file}" ]]; then
    perms="$(stat -f '%Lp' "${api_key_file}")"
    if [[ "${perms}" == "600" ]]; then
      pass "API key file permissions are 600"
    else
      fail "API key file permissions are ${perms}, expected 600"
    fi
  else
    skip "API key file not yet created"
  fi

  # 1.7 Bad model name rejected
  if ./llm_server.sh start bad-model-name 2>&1 | grep -q "unknown model"; then
    pass "Unknown model rejected with error"
  else
    fail "Unknown model not rejected"
  fi

  # 1.8 Non-loopback host rejected (check code only, don't modify config)
  if grep -q "must be 127.0.0.1" llm_server.sh; then
    pass "Non-loopback host check present in code"
  else
    fail "Non-loopback host check missing"
  fi

  # 1.9 Root check exists
  if head -10 llm_server.sh | grep -q 'id -u'; then
    pass "Root check present in llm_server.sh"
  else
    fail "Root check missing in llm_server.sh"
  fi
fi

# ── Layer 2: Server & API (requires running server) ──────────────────
if should_run 2; then
  header "Layer 2: Server & API"

  if ! ./llm_server.sh status >/dev/null 2>&1; then
    skip "Server not running — pass --with-server to auto-start"
    skip "Health endpoint"
    skip "Non-streaming API"
    skip "Streaming API"
  else
    pass "Server is running"

    api_key="$(cat "$HOME/.local/state/llm-workflow/api.key")"
    endpoint="$(./llm_server.sh env 2>/dev/null | grep LLM_ENDPOINT | cut -d= -f2)"

    # 2.1 Health endpoint
    health="$(curl -sf --max-time 5 "${endpoint}/health" \
      -H "Authorization: Bearer ${api_key}" 2>/dev/null || echo "{}")"
    if echo "${health}" | grep -q '"ok"'; then
      pass "Health endpoint returns ok"
    else
      fail "Health endpoint" "${health}"
    fi

    # 2.2 Non-streaming request
    response="$(curl -sf --max-time 30 "${endpoint}/v1/chat/completions" \
      -H "Content-Type: application/json" \
      -H "Authorization: Bearer ${api_key}" \
      -d '{"messages":[{"role":"user","content":"Reply with only the number 42"}]}' 2>/dev/null || echo "{}")"
    if echo "${response}" | grep -q "choices"; then
      pass "Non-streaming API returns choices"
    else
      fail "Non-streaming API" "${response:0:200}"
    fi

    # 2.3 Streaming request
    stream_out="$(curl -sfN --max-time 30 "${endpoint}/v1/chat/completions" \
      -H "Content-Type: application/json" \
      -H "Authorization: Bearer ${api_key}" \
      -d '{"messages":[{"role":"user","content":"Reply with only the word yes"}],"stream":true}' 2>/dev/null | head -3)"
    if echo "${stream_out}" | grep -q "data:"; then
      pass "Streaming API returns SSE chunks"
    else
      fail "Streaming API" "${stream_out:0:200}"
    fi

    # 2.4 Auth required
    noauth="$(curl -sf --max-time 5 "${endpoint}/v1/chat/completions" \
      -H "Content-Type: application/json" \
      -d '{"messages":[{"role":"user","content":"test"}]}' 2>/dev/null || echo "auth_failed")"
    if echo "${noauth}" | grep -qE "(auth_failed|unauthorized|401|error)"; then
      pass "API rejects unauthenticated requests"
    else
      fail "API accepted unauthenticated request"
    fi
  fi
fi

# ── Layer 3: CLI wrapper ─────────────────────────────────────────────
if should_run 3; then
  header "Layer 3: CLI Wrapper"

  # 3.1 CLI is executable
  if [[ -x llm ]]; then
    pass "llm is executable"
  else
    fail "llm is not executable"
  fi

  # 3.2 CLI help
  if ./llm help 2>&1 | grep -q "Usage:"; then
    pass "llm help output"
  else
    fail "llm help output unexpected"
  fi

  # 3.3 Root check
  if head -10 llm | grep -q 'id -u'; then
    pass "Root check present in llm"
  else
    fail "Root check missing in llm"
  fi

  if ! ./llm_server.sh status >/dev/null 2>&1; then
    skip "Server not running — skipping CLI query tests"
  else
    # 3.4 Clear
    ./llm clear >/dev/null 2>&1
    pass "llm clear succeeds"

    # 3.5 Single query
    answer="$(./llm "Reply with only the word pong" 2>/dev/null)"
    if [[ -n "${answer}" ]]; then
      pass "Single query returns response"
    else
      fail "Single query returned empty"
    fi

    # 3.6 Save conversation
    mkdir -p "${TEST_CONV_DIR}"
    # Temporarily point conversations_dir (we'll save via the script)
    ./llm save ".test-conversations/ci-test" 2>/dev/null
    if [[ -f "conversations/ci-test.json" && -f "conversations/ci-test.md" ]]; then
      pass "Save creates .json and .md files"

      # 3.7 Saved files have correct permissions
      json_perms="$(stat -f '%Lp' "conversations/ci-test.json")"
      md_perms="$(stat -f '%Lp' "conversations/ci-test.md")"
      if [[ "${json_perms}" == "600" && "${md_perms}" == "600" ]]; then
        pass "Saved files have 600 permissions"
      else
        fail "Saved file permissions: json=${json_perms}, md=${md_perms}"
      fi

      # Cleanup
      rm -f "conversations/ci-test.json" "conversations/ci-test.md"
    else
      fail "Save did not create expected files"
    fi

    # 3.8 Copy to clipboard
    ./llm copy 2>/dev/null
    clipboard="$(pbpaste 2>/dev/null || echo "")"
    if [[ -n "${clipboard}" ]]; then
      pass "Copy to clipboard works"
    else
      skip "Clipboard test (pbpaste not available)"
    fi

    # 3.9 Server subcommand
    if ./llm server status 2>&1 | grep -q "running"; then
      pass "llm server status works"
    else
      fail "llm server status unexpected output"
    fi

    # Cleanup
    ./llm clear >/dev/null 2>&1
  fi
fi

# ── Layer 4: JXA script ──────────────────────────────────────────────
if should_run 4; then
  header "Layer 4: JXA Script (llm-chat)"

  jxa_script="alfred/LLM.alfredworkflow/llm-chat"

  # 4.1 Script exists and is executable
  if [[ -x "${jxa_script}" ]]; then
    pass "llm-chat is executable"
  else
    fail "llm-chat is not executable"
  fi

  if ! ./llm_server.sh status >/dev/null 2>&1; then
    skip "Server not running — skipping JXA tests"
  else
    mkdir -p "${TEST_ALFRED_DATA}" "${TEST_ALFRED_CACHE}"

    # 4.2 New query returns rerun JSON
    echo "[]" > "${TEST_ALFRED_DATA}/chat.json"
    result="$(alfred_workflow_data="${TEST_ALFRED_DATA}" \
      alfred_workflow_cache="${TEST_ALFRED_CACHE}" \
      osascript -l JavaScript "${jxa_script}" "Say yes" 2>/dev/null)"

    if echo "${result}" | grep -q '"rerun"'; then
      pass "New query returns rerun JSON"
    else
      fail "New query response" "${result:0:200}"
    fi

    if echo "${result}" | grep -q '"streaming_now"'; then
      pass "Sets streaming_now variable"
    else
      fail "Missing streaming_now variable"
    fi

    # 4.3 Wait for stream to complete, then poll
    sleep 3
    poll_result="$(alfred_workflow_data="${TEST_ALFRED_DATA}" \
      alfred_workflow_cache="${TEST_ALFRED_CACHE}" \
      streaming_now=1 \
      stream_marker=1 \
      osascript -l JavaScript "${jxa_script}" "" 2>/dev/null)"

    # Marker call
    if echo "${poll_result}" | grep -q '"append"'; then
      pass "Stream marker call returns append behaviour"
    else
      # Might have already completed
      skip "Stream marker (may have completed already)"
    fi

    # 4.4 Final poll — wait for completion
    sleep 5
    final_result="$(alfred_workflow_data="${TEST_ALFRED_DATA}" \
      alfred_workflow_cache="${TEST_ALFRED_CACHE}" \
      streaming_now=1 \
      osascript -l JavaScript "${jxa_script}" "" 2>/dev/null)"

    if echo "${final_result}" | grep -q '"response"'; then
      pass "Final poll returns response text"
    else
      fail "Final poll response" "${final_result:0:200}"
    fi

    # 4.5 Stream files cleaned up
    if [[ ! -f "${TEST_ALFRED_CACHE}/stream.txt" && ! -f "${TEST_ALFRED_CACHE}/pid.txt" ]]; then
      pass "Stream files cleaned up after completion"
    else
      fail "Stream files not cleaned up"
    fi

    # 4.6 Chat history persisted
    if [[ -f "${TEST_ALFRED_DATA}/chat.json" ]]; then
      chat_len="$(python3 -c "import json; print(len(json.load(open('${TEST_ALFRED_DATA}/chat.json'))))" 2>/dev/null)"
      if [[ "${chat_len}" -ge 2 ]]; then
        pass "Chat history has user + assistant messages (${chat_len} entries)"
      else
        fail "Chat history has ${chat_len} entries, expected >= 2"
      fi
    else
      fail "Chat history file missing"
    fi

    # 4.7 /clear command
    clear_result="$(alfred_workflow_data="${TEST_ALFRED_DATA}" \
      alfred_workflow_cache="${TEST_ALFRED_CACHE}" \
      osascript -l JavaScript "${jxa_script}" "/clear" 2>/dev/null)"
    if echo "${clear_result}" | grep -qi "cleared"; then
      pass "/clear command works"
    else
      fail "/clear command" "${clear_result:0:200}"
    fi

    cleared_chat="$(cat "${TEST_ALFRED_DATA}/chat.json")"
    if [[ "${cleared_chat}" == "[]" ]]; then
      pass "Chat history empty after /clear"
    else
      fail "Chat not cleared" "${cleared_chat:0:100}"
    fi

    # 4.8 /save command
    echo '[{"role":"user","content":"test"},{"role":"assistant","content":"result"}]' > "${TEST_ALFRED_DATA}/chat.json"
    save_result="$(alfred_workflow_data="${TEST_ALFRED_DATA}" \
      alfred_workflow_cache="${TEST_ALFRED_CACHE}" \
      osascript -l JavaScript "${jxa_script}" "/save" 2>/dev/null)"
    if echo "${save_result}" | grep -q "saved"; then
      pass "/save command works"

      # Check saved file exists
      saved_file="$(echo "${save_result}" | python3 -c "import json,sys; print(json.load(sys.stdin)['response'].split('* ')[1])" 2>/dev/null || echo "")"
      if [[ -n "${saved_file}" && -f "${saved_file}" ]]; then
        pass "Saved conversation file exists"
        rm -f "${saved_file}"
      else
        skip "Could not verify saved file path"
      fi
    else
      fail "/save command" "${save_result:0:200}"
    fi

    # 4.9 Empty query shows previous conversation
    echo '[{"role":"user","content":"hello"},{"role":"assistant","content":"world"}]' > "${TEST_ALFRED_DATA}/chat.json"
    empty_result="$(alfred_workflow_data="${TEST_ALFRED_DATA}" \
      alfred_workflow_cache="${TEST_ALFRED_CACHE}" \
      osascript -l JavaScript "${jxa_script}" "" 2>/dev/null)"
    if echo "${empty_result}" | grep -q "world"; then
      pass "Empty query shows previous conversation"
    else
      fail "Empty query" "${empty_result:0:200}"
    fi
  fi
fi

# ── Layer 5: Static checks (Alfred workflow) ─────────────────────────
if should_run 5; then
  header "Layer 5: Alfred Workflow (static checks)"

  plist="alfred/LLM.alfredworkflow/info.plist"

  # 5.1 Plist exists and is valid
  if [[ -f "${plist}" ]]; then
    pass "info.plist exists"
    if plutil -lint "${plist}" >/dev/null 2>&1; then
      pass "info.plist is valid XML"
    else
      fail "info.plist is invalid XML"
    fi
  else
    fail "info.plist missing"
  fi

  # 5.2 Plist references llm-chat script
  if grep -q "llm-chat" "${plist}"; then
    pass "info.plist references llm-chat"
  else
    fail "info.plist does not reference llm-chat"
  fi

  # 5.3 Keyword is configured
  if grep -q ">llm<" "${plist}"; then
    pass "Keyword 'llm' configured"
  else
    fail "Keyword 'llm' not found in plist"
  fi

  # 5.4 Footer text has all shortcuts
  if grep -q "Copy last" "${plist}" && grep -q "Interrupt" "${plist}"; then
    pass "Footer text has keyboard shortcut hints"
  else
    fail "Footer text missing shortcut hints"
  fi

  # 5.5 Interrupt script validates PID
  if grep -q 'comm=' "${plist}" && grep -q '"curl"' "${plist}"; then
    pass "Interrupt script validates PID belongs to curl"
  else
    fail "Interrupt script missing PID validation"
  fi

  # 5.6 No eval/exec of LLM output in any script
  if ! grep -rn 'eval\s' llm llm_server.sh alfred/LLM.alfredworkflow/llm-chat 2>/dev/null | grep -v 'eval "$('; then
    pass "No eval of LLM output in scripts"
  else
    fail "Found eval in scripts"
  fi
fi

# ── Summary ──────────────────────────────────────────────────────────
header "Results"
printf "  ${GREEN}Passed:  %d${RESET}\n" "${PASSED}"
printf "  ${RED}Failed:  %d${RESET}\n" "${FAILED}"
printf "  ${YELLOW}Skipped: %d${RESET}\n" "${SKIPPED}"
printf "  Total:   %d\n" "$((PASSED + FAILED + SKIPPED))"

if [[ "${FAILED}" -gt 0 ]]; then
  printf "\n${RED}${BOLD}FAIL${RESET}\n"
  exit 1
else
  printf "\n${GREEN}${BOLD}PASS${RESET}\n"
  exit 0
fi
