# LLM Workflow — Testing & Verification

> **Living document** — updated as the project evolves.

Testing is incremental — each layer is verified before building on it.

## Layer 1: Server management (`llm_server.sh`)

```bash
# Start the server
./llm_server.sh start
# → Verify: PID file created, process running
cat ~/.local/state/llm-workflow/server.pid
ps -p $(cat ~/.local/state/llm-workflow/server.pid)

# Check health (may take time on first model load)
API_KEY=$(cat ~/.local/state/llm-workflow/api.key)
curl -H "Authorization: Bearer $API_KEY" http://127.0.0.1:8787/health

# Check status
./llm_server.sh status

# Stop the server
./llm_server.sh stop
# → Verify: process killed, PID file removed

# Ensure (idempotent start)
./llm_server.sh ensure
./llm_server.sh ensure  # should say "already running"
```

## Layer 2: Raw API verification

```bash
API_KEY=$(cat ~/.local/state/llm-workflow/api.key)

# Non-streaming request
curl -s http://127.0.0.1:8787/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer $API_KEY" \
  -d '{"messages":[{"role":"user","content":"Say hello in one word"}]}'

# Streaming request (verify SSE chunks)
curl -sN http://127.0.0.1:8787/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer $API_KEY" \
  -d '{"messages":[{"role":"user","content":"Say hello"}],"stream":true}'
# → Verify: lines like `data: {"choices":[{"delta":{"content":"Hello"}}]}`
```

## Layer 3: CLI wrapper (`llm`)

```bash
# Single query
./llm "What is 2+2"
# → Verify: prints answer and exits

# Server management
./llm server status

# Interactive mode
./llm
# → Type a question, verify response streams
# → Type /clear, verify "Conversation cleared"
# → Type a question, then /save test
# → Verify: conversations/test.json and test.md created
# → Type /copy, paste somewhere to verify clipboard
# → Type /quit to exit

# Verify conversation files have correct permissions
ls -la conversations/
# → Should show -rw------- (600)
```

## Layer 4: JXA script (`llm-chat`)

```bash
# Set required Alfred env vars for testing outside Alfred
export alfred_workflow_data="/tmp/llm-test-data"
export alfred_workflow_cache="/tmp/llm-test-cache"
mkdir -p "$alfred_workflow_data" "$alfred_workflow_cache"

# Test with a query (server must be running)
osascript -l JavaScript alfred/LLM.alfredworkflow/llm-chat "What is 2+2"
# → Verify: returns JSON with "rerun" and "response" keys

# Simulate polling loop
streaming_now=1 osascript -l JavaScript alfred/LLM.alfredworkflow/llm-chat ""
# → Should read stream file and return accumulated text

# Verify cleanup after completion
ls /tmp/llm-test-cache/
# → stream.txt and pid.txt should be removed after completion

# Test /clear command
osascript -l JavaScript alfred/LLM.alfredworkflow/llm-chat "/clear"
# → Verify: returns "Conversation cleared" response

# Test /save command
osascript -l JavaScript alfred/LLM.alfredworkflow/llm-chat "/save"
# → Verify: returns path to saved file
```

## Layer 5: Alfred workflow (manual testing)

### Installation

```bash
# Find your Alfred workflows directory (check sync folder if set)
defaults read com.runningwithcrayons.Alfred-Preferences syncfolder 2>/dev/null

# Symlink workflow into Alfred's directory
ln -sf ~/repositories/llm-workflow/alfred/LLM.alfredworkflow \
  ~/alfred/Alfred.alfredpreferences/workflows/LLM.alfredworkflow
```

Or: Open Alfred Preferences → Workflows → + → drag the `LLM.alfredworkflow` folder.

### Functional tests

1. **Basic query**: Open Alfred, type `llm hello` → verify Text View opens, shows "Querying local LLM…", then streams response
2. **Follow-up**: After response, press `↩` → verify Alfred re-opens for new input → type follow-up → verify context is preserved
3. **New chat**: Press `⌘↩` → verify chat clears and Alfred re-opens
4. **Copy last**: Press `⌥↩` → paste somewhere → verify last answer is in clipboard
5. **Copy all**: Press `⌃↩` → paste → verify full conversation is in clipboard
6. **Interrupt**: Start a long query, press `⇧↩` → verify generation stops
7. **Commands**: Type `llm /clear` → verify clear message. Type `llm /save` → verify save message with path

### Debugging

Open Alfred Preferences → Workflows → LLM Chat → click debugger icon (🐛) or press `⌘D`.
- Check for script errors in the debugger output
- Verify environment variables are set correctly
- Check that `alfred_workflow_data` and `alfred_workflow_cache` directories exist

## Error Cases to Verify

| Scenario | Expected behavior |
|----------|-------------------|
| Server not running, CLI query | "Error: server failed to start" with log path |
| Server not running, Alfred query | Curl fails, JXA shows error message |
| Invalid model name | "Error: unknown model" with available models list |
| Non-loopback host in config | "Error: server.host must be 127.0.0.1..." |
| Config owned by another user | "Error: config.yaml is owned by..." |
| Connection stall (server killed mid-stream) | "[Connection Stalled]" message after timeout |
| Running as root | "Error: refusing to run as root" |
| Non-GGUF model repo | Server exits with HF API error in log |
| Reasoning model (e.g., gpt-oss-120b) | CLI: reasoning in dim text, content normal. Alfred: shows reasoning as progress, then final content |

## What's Automated vs Manual

- **Layers 1–4**: Fully automated via `./test.sh`
- **Layer 5**: Must be tested manually in Alfred (no API for Alfred UI automation)

### Running the test suite

```bash
# All tests (requires running server)
./test.sh

# Auto-manage server lifecycle
./test.sh --with-server

# Single layer
./test.sh --layer 2

# Layers:
#   1 = Config & server script (static + env checks)
#   2 = Server & API (health, streaming, auth)
#   3 = CLI wrapper (query, save, copy, clear)
#   4 = JXA script (streaming loop, commands, cleanup)
#   5 = Alfred workflow (static plist checks)
```
