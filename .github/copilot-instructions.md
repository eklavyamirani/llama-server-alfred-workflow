# Copilot Instructions for llm-workflow

## Architecture

This project wraps llama.cpp's `llama-server` with two client interfaces:

- **`llm`** (bash) — CLI for interactive REPL and single-shot queries
- **`alfred/LLM.alfredworkflow/llm-chat`** (JXA / JavaScript for Automation) — Alfred Text View integration with streaming via `rerun: 0.1` polling

Both clients talk to `llama-server` running on `localhost:8787` via its OpenAI-compatible `/v1/chat/completions` endpoint. The server is managed by `llm_server.sh`. Config lives in `config.yaml` (YAML, parsed with shell `grep`/`awk` — no YAML library).

### Streaming pattern (Alfred)

The JXA script follows the [alfredapp/openai-workflow](https://github.com/alfredapp/openai-workflow) architecture: `curl` writes SSE chunks to a temp file in the background, and the script returns `{ rerun: 0.1 }` JSON so Alfred re-runs it every 100ms to read accumulated output. The response JSON uses `behaviour: { response: "replacelast", scroll: "end" }` to update the Text View progressively.

### Reasoning models

Models like `gpt-oss-120b` emit `reasoning_content` (chain-of-thought) before `content` in SSE deltas. Both clients handle this: JXA shows only final `content` (using reasoning as a progress indicator), CLI shows reasoning in dim ANSI text.

## Build & Test

There is no build step. Scripts are bash and JXA (interpreted).

```bash
# Run full test suite (43 tests, requires running server)
./test.sh

# Auto-start server, test, then stop
./test.sh --with-server

# Run a single test layer
./test.sh --layer 1   # Config & server script
./test.sh --layer 2   # Server API (health, streaming, auth)
./test.sh --layer 3   # CLI wrapper
./test.sh --layer 4   # JXA script
./test.sh --layer 5   # Alfred workflow static checks
```

## Security Constraints

These are **mandatory** — see `docs/SECURITY.md` for the full threat model:

- Scripts must refuse to run as root (`id -u` check at top)
- Server must bind to `127.0.0.1` only — non-loopback hosts are rejected
- LLM output is **never executed** — display only, never passed to `eval`, `sh -c`, or similar
- User input must be JSON-serialized (`JSON.stringify` in JXA, `python3 json.dumps` in bash) — never string-interpolated into commands or request bodies
- PID must be validated (check process name is `curl`) before `kill`
- Flags `--slot-save-path`, `--media-path`, `--path` are blocked in `extra_args`
- All files containing user data (conversations, API keys) must be written with `600` permissions
- The API key at `~/.local/state/llm-workflow/api.key` is generated from `/dev/urandom`

## Key Conventions

- **No pip/npm dependencies.** Only macOS built-ins: bash, curl, python3 (for JSON only), osascript, pbcopy
- **Config is parsed with shell tools**, not a YAML library. `cfg_get`, `cfg_get_nested`, `cfg_get_model_hf`, `cfg_get_extra_args` in `llm_server.sh` use `grep`/`awk`/`sed`. Keep the YAML structure simple (no anchors, multi-line strings, or complex nesting)
- **JXA uses Objective-C bridge** (`$.NSFileManager`, `$.NSTask`, `$.NSString`) — not Node.js APIs. The shebang is `#!/usr/bin/osascript -l JavaScript`
- **Alfred Text View JSON protocol**: scripts return `{ response, behaviour, rerun, variables, footer }`. See `readStream()` in `llm-chat` for the full pattern
- **Living docs** in `docs/`: `PLAN.md` (architecture), `SECURITY.md` (threat model), `TESTING.md` (test strategy). Update these when making architectural changes
- **`trash` over `rm`**: use the `trash` command (available on this machine) instead of `rm` for file deletion
