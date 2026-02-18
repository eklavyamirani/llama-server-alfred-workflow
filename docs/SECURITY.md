# LLM Workflow — Threat Model & Security

> **Living document** — updated as the project evolves.

## Threat Surface Summary

This system runs a local HTTP server (llama-server) and accepts user input through CLI and Alfred, which is passed to the LLM. The primary risk is that the server, scripts, or LLM output could be exploited to compromise the local machine.

## Threats

### T1: Network exposure of llama-server

**Risk:** llama-server listens on a TCP port. If bound to `0.0.0.0`, any device on the network (or internet if port-forwarded) can send requests, abuse compute, or interact with the model.

**Mitigations:**
- Bind to `127.0.0.1` only (never `0.0.0.0`) — **enforced in `llm_server.sh`** which rejects any non-loopback host
- Set `--api-key` with a randomly generated key, stored in a file with `600` permissions — even local apps must authenticate
- Disable `--slots` endpoint (exposes internal state) — included in default `extra_args`
- Disable `--webui` (unnecessary attack surface) — included in default `extra_args`
- Block `--slot-save-path` (prevents writing kv cache to disk via API) — **filtered in `llm_server.sh`**
- Block `--media-path` (prevents file:// URL access to local files) — **filtered in `llm_server.sh`**
- Block `--path` (no static file serving) — **filtered in `llm_server.sh`**

### T2: Prompt injection via user input

**Risk:** A user query (especially from Alfred, which may contain pasted/crafted text) could contain prompt injection attempting to override the system prompt or trick the model into harmful output.

**Mitigations:**
- System prompt is loaded from a file, not from user input — separation is enforced in the message array construction
- User input is always placed in `{"role": "user"}` messages, never concatenated into system prompt
- The JXA script and CLI both use JSON serialization (`JSON.stringify`) for the request body — no string interpolation of user input into shell commands or raw JSON
- LLM output is treated as **untrusted display-only text** — it is never executed, eval'd, or passed to a shell

### T3: Command injection via LLM output

**Risk:** If LLM output were piped to a shell, `eval`, or `osascript`, a crafted response could execute arbitrary commands.

**Mitigations:**
- LLM responses are **never executed** — they are only displayed in Alfred Text View or printed to stdout
- The `pbcopy` clipboard action uses Alfred's built-in clipboard output (which takes a string argument), not `echo "$response" | pbcopy` (which could be exploited with special characters)
- No `eval`, `exec`, `system()`, or `sh -c` is ever called with LLM output as input
- Save-to-file writes raw text content, never interprets it

### T4: Command injection via config/system-prompt files

**Risk:** If `config.yaml` or `system-prompt.md` are writable by other users or processes, they could inject malicious arguments into the llama-server launch command.

**Mitigations:**
- `config.yaml` ownership is validated — must be owned by the current user
- World-readable permissions trigger a warning suggesting `chmod 600`
- Server arguments are constructed as an array (not a string), preventing shell injection through config values
- `llama_server_path` is validated to point to an existing executable before launching
- Dangerous flags (`--slot-save-path`, `--media-path`, `--path`) are blocked even if added to `extra_args`

### T5: Privilege escalation / sudo

**Risk:** Scripts could accidentally or maliciously invoke `sudo`, or the llama-server could be run as root.

**Mitigations:**
- `llm_server.sh` and `llm` both **refuse to run as root** — they check `$(id -u)` and exit if `0`
- No script uses `sudo` anywhere
- PID file and log file are stored in user-owned directories (`~/.local/state/llm-workflow/`), not system directories

### T6: Temp file race conditions

**Risk:** The streaming architecture uses temp files (`stream.txt`, `pid.txt`) in Alfred's cache directory. Another process could race to modify these files.

**Mitigations:**
- Temp files are stored in `alfred_workflow_cache` (user-private directory under `~/Library/Caches/`)
- PID file is used only to signal the curl process to stop — even if tampered with, the worst case is killing a wrong process (mitigated by validating the PID belongs to a `curl` process before killing)
- Stream file is read-only by the JXA script, written only by curl — no sensitive data flows through it (just LLM text)

### T7: Conversation history data at rest

**Risk:** Saved conversations may contain sensitive information (API keys, passwords, personal data that the user discussed with the LLM).

**Mitigations:**
- Conversation files in `conversations/` are stored with `600` permissions (user-read-only)
- CLI chat state in `~/.local/state/llm-workflow/` is also `600`
- JXA `writeFile()` sets `600` permissions on all files it creates

> **⚠️ Important:** Conversations are stored in **plaintext**. Be mindful of what you share with the LLM — do not paste API keys, passwords, or other secrets into queries.

### T8: Alfred workflow supply chain

**Risk:** The workflow is installed by symlinking/copying into Alfred's workflows directory. A tampered workflow could execute arbitrary code.

**Mitigations:**
- The workflow is local-only (not distributed via Alfred Gallery), so supply chain is limited to the local filesystem
- All scripts are human-readable (JXA, bash) — no compiled binaries in the workflow
- Verify workflow contents by inspecting `alfred/LLM.alfredworkflow/llm-chat` and `info.plist`

### T9: API key file security

**Risk:** The auto-generated API key for llama-server could be leaked.

**Mitigations:**
- API key file stored at `~/.local/state/llm-workflow/api.key` with `600` permissions
- Key is generated using `/dev/urandom` (cryptographically random)
- Key is passed to curl via `--header` (appears in process list briefly) — acceptable for localhost-only use

## Security Checklist

All items are implemented in code:

- [x] `llm_server.sh`: Refuse to run as root (`id -u` check)
- [x] `llm_server.sh`: Bind to `127.0.0.1` only (rejects non-loopback hosts)
- [x] `llm_server.sh`: Generate and use API key (`/dev/urandom`, `600` perms)
- [x] `llm_server.sh`: Block `--slot-save-path`, `--media-path`, `--path` in extra_args
- [x] `llm_server.sh`: Validate config file ownership and warn on world-readable
- [x] `llm_server.sh`: Validate `llama_server_path` exists and is executable
- [x] `llm`: Refuse to run as root
- [x] `llm-chat` (JXA): Never execute LLM output — display only
- [x] `llm-chat` (JXA): JSON-serialize all user input (`JSON.stringify`)
- [x] `llm-chat` (JXA): Validate PID belongs to `curl` before killing
- [x] Save action: Write files with `600` permissions (both CLI and JXA)
- [x] API key file: `600` permissions, cryptographically random
