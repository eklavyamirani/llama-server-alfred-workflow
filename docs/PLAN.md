# LLM Workflow — Design & Architecture

> **Living document** — updated as the project evolves.

## Problem

Create a workflow that allows invoking local LLMs (via llama.cpp) from both the command line and Alfred, with an interactive conversational UI in Alfred, configurable models, and the ability to copy output, ask follow-ups, and save conversations.

## Reference

Based on architecture from [alfredapp/openai-workflow](https://github.com/alfredapp/openai-workflow) — adapted for local llama-server instead of OpenAI API.

Key patterns from the reference workflow:
- Uses **JXA (JavaScript for Automation)** as the script language (osascript -l JavaScript)
- Uses Alfred's **Text View** (`alfred.workflow.userinterface.text`) for rich markdown rendering — NOT Script Filter items
- Streams via `curl --output <file>` in background + `rerun: 0.1` polling loop
- Tracks PID of curl process for interruption support
- Manages conversation history as JSON array in `alfred_workflow_data`
- Uses `response` + `behaviour` JSON keys (`replacelast`, `append`, `scroll: end`) for progressive text updates
- Keyboard shortcuts via Text View footer: `↩ Ask question · ⌘↩ New chat · ⌥↩ Copy last · ⌃↩ Copy all · ⇧↩ Interrupt`

## Architecture

### Approach: llama-server as backend + JXA/bash scripts as interface

1. **`llama-server`** runs as a persistent background daemon, exposing an OpenAI-compatible API on localhost:8787
2. **A JXA script** (`llm-chat`) handles the Alfred Text View interaction — streaming, conversation history, progressive display
3. **A bash CLI wrapper** (`llm`) provides terminal access to the same server
4. Both share the same server, config, and system prompt

### Why this architecture

- **llama-server** stays loaded in memory → fast responses (no model reload per query)
- **JXA script** integrates natively with Alfred's Text View for rich markdown streaming
- **Shared server** means CLI and Alfred conversations don't conflict
- **curl-based streaming** writes to a temp file that the rerun loop reads progressively

### Models (configurable)

- **Qwen/Qwen3-Coder-Next-GGUF** (coding focus)
- **unsloth/Qwen3-30B-A3B-GGUF** (default, fast MoE)
- **ggml-org/gpt-oss-120b-GGUF** (best quality)
- **ggml-org/gpt-oss-20b-GGUF** (faster)

## Directory Structure

```
~/repositories/llm-workflow/
├── docs/
│   ├── PLAN.md               # This document
│   ├── SECURITY.md           # Threat model and security checklist
│   └── TESTING.md            # Testing strategy and verification steps
├── test.sh                # Automated test suite (43 tests, layers 1-5)
├── README.md                 # Setup, usage, configuration reference
├── config.yaml               # Model configs, server settings, paths
├── system-prompt.md          # Configurable system prompt (markdown)
├── llm                       # CLI entry point (bash script)
├── llm_server.sh             # Start/stop/restart llama-server daemon
├── conversations/            # Saved conversation files
└── alfred/
    └── LLM.alfredworkflow/   # Alfred workflow directory
        ├── info.plist         # Workflow definition
        ├── llm-chat           # JXA script for chat
        └── icon.png           # Workflow icon
```

## Component Details

### `config.yaml`
- `llama_server_path`: path to llama-server binary
- `models`: dict of model name → HF repo string
- `default_model`: `qwen3-30b` (default, fast MoE — cached locally)
- `server.host`: must be `127.0.0.1` (enforced)
- `server.port`: `8787`
- `server.ctx_size`: `0` (auto from model)
- `server.extra_args`: additional llama-server flags (dangerous flags blocked)
- `system_prompt_file`: path to system-prompt.md
- `conversations_dir`: path to conversations/

### `llm_server.sh`
Server lifecycle management:
- `start [model]`: Launch llama-server, write PID file, generate API key
- `stop`: Graceful shutdown with force-kill fallback
- `restart [model]`: Stop + start
- `status`: Running state + health check
- `ensure`: Start only if not running (used for auto-start)
- `wait [seconds]`: Poll `/health` until ready
- `env`: Print connection vars for other scripts

### `llm` (CLI)
- `llm` → interactive REPL with `/save`, `/clear`, `/copy`, `/history` commands
- `llm "question"` → single query with streaming output
- `llm server start|stop|status` → server management
- Auto-starts server if not running
- Supports `reasoning_content` (chain-of-thought) models: reasoning tokens shown in dim text, actual content in normal text

### `llm-chat` (JXA)
Alfred Text View script (adapted from openai-workflow):
- `startStream()`: curl to localhost, writes SSE to temp file
- `readStream()`: Parses accumulated SSE, returns JSON for Text View
- Separates `reasoning_content` and `content` — shows only final content in Text View, uses reasoning as progress indicator while content is pending
- `appendChat()`/`readChat()`: JSON conversation history
- `markdownChat()`: Renders conversation with `# ⊙ You` / `# ⊚ Assistant` headers
- Handles `/clear` and `/save` commands inline
- Stall detection with configurable timeout

### Alfred Workflow
- **Keyword**: `llm` → Text View
- **Text View**: Markdown rendering, streaming via rerun, configurable footer
- **Actions**: Enter (follow-up), ⌘↩ (new chat), ⌥↩ (copy last), ⌃↩ (copy all), ⇧↩ (interrupt)
- **External Trigger**: `continue_chat` for re-entry
- **User Configuration**: workflow dir, host, port, max context, timeout

## Notes & Considerations

- **No pip dependencies**: Scripts use bash + curl + JXA (all built into macOS). Python3 (macOS built-in) used only for JSON manipulation in CLI
- **Server lifecycle**: Model loading takes time on first start; scripts poll `/health`
- **Alfred streaming**: `rerun: 0.1` polls temp file, returns progressive text with `replacelast` behaviour
- **Reasoning models**: Models that emit `reasoning_content` (chain-of-thought) are supported. JXA shows only final `content`; CLI shows reasoning in dim text. While reasoning is in progress, JXA shows reasoning tokens as a progress indicator
- **Stall detection**: If stream file not modified for timeout seconds, shows `[Connection Stalled]`
- **Session persistence**: Chat history as JSON in `alfred_workflow_data` (Alfred) / `~/.local/state/llm-workflow/` (CLI)
- **Alfred sync folder**: Alfred preferences may be synced to a custom location (e.g., `~/alfred/`). Check `defaults read com.runningwithcrayons.Alfred-Preferences syncfolder` to find the correct workflows directory
- **Port 8787**: Avoids conflicts with common dev server ports
- **Model repos must be GGUF**: HuggingFace repos must contain GGUF-format models (e.g., `Qwen/Qwen3-Coder-Next-GGUF`, not `Qwen/Qwen3-Coder-Next`)
