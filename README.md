# LLM Workflow

Chat with local language models from the command line and Alfred on macOS, powered by [llama.cpp](https://github.com/ggml-org/llama.cpp).

## Features

- **CLI**: Interactive conversations or single-shot queries from the terminal
- **Alfred**: Rich streaming chat UI with keyboard shortcuts for follow-ups, copy, and save
- **Local & private**: Everything runs on your machine — no data leaves localhost
- **Configurable**: Switch models, customize system prompts, tune server settings
- **Reasoning model support**: Models with chain-of-thought (e.g., gpt-oss) show reasoning dimmed in CLI, content-only in Alfred

## Prerequisites

- **macOS** (uses JXA, Alfred, and Metal for GPU acceleration)
- **llama.cpp** built from source — [build instructions](https://github.com/ggml-org/llama.cpp/blob/master/docs/build.md)
- **Alfred 5** with [Powerpack](https://www.alfredapp.com/powerpack/) (for the Alfred workflow)
- A model available via HuggingFace (auto-downloaded on first use)

## Setup

### 1. Configure

Edit `config.yaml` — at minimum, set the path to your `llama-server` binary:

```yaml
llama_server_path: /path/to/llama.cpp/build/bin/llama-server
```

### 2. Customize system prompt (optional)

Edit `system-prompt.md` with your preferred assistant persona.

### 3. Add to PATH

```bash
ln -sf ~/repositories/llm-workflow/llm ~/.local/bin/llm
```

### 4. Install Alfred workflow

Find your Alfred workflows directory. If you use Alfred sync, it may be in a custom location:

```bash
# Check sync folder (if set)
defaults read com.runningwithcrayons.Alfred-Preferences syncfolder 2>/dev/null
# Default (no sync): ~/Library/Application Support/Alfred/Alfred.alfredpreferences/workflows/
# Synced example:    ~/alfred/Alfred.alfredpreferences/workflows/
```

Then symlink:

```bash
ln -sf ~/repositories/llm-workflow/alfred/LLM.alfredworkflow \
  ~/alfred/Alfred.alfredpreferences/workflows/LLM.alfredworkflow
```

Or drag `alfred/LLM.alfredworkflow` into Alfred Preferences → Workflows.

### 5. Start the server

```bash
llm server start
```

The server auto-downloads the model on first run (requires internet). Subsequent starts are fast.

## Usage — CLI

```bash
# Interactive conversation
llm

# Single question
llm "How do I check if my Lua config in a remote git repo is updated?"

# Server management
llm server start          # Start with default model
llm server start gpt-oss-120b  # Start with specific model
llm server stop
llm server status
llm server restart

# Conversation management
llm save                  # Save current conversation
llm save my-session       # Save with custom name
llm clear                 # Clear conversation history
llm copy                  # Copy last response to clipboard
```

### Interactive commands

| Command | Description |
|---------|-------------|
| `/save [name]` | Save conversation to `conversations/` |
| `/clear` | Clear conversation history |
| `/copy` | Copy last response to clipboard |
| `/history` | Show conversation summary |
| `/quit` | Exit |

## Usage — Alfred

Open Alfred and type `llm` followed by your question:

```
llm how do I check if my lua config in a remote git repo is updated when I run neovim
```

### Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| `↩` | Ask a follow-up question |
| `⌘↩` | Clear and start new chat |
| `⌥↩` | Copy last answer to clipboard |
| `⌃↩` | Copy full conversation to clipboard |
| `⇧↩` | Interrupt generation |

### Alfred commands

| Input | Action |
|-------|--------|
| `llm <question>` | Ask a question |
| `llm /clear` | Clear conversation |
| `llm /save` | Save conversation to file |

## Configuration

### `config.yaml`

| Key | Description | Default |
|-----|-------------|---------|
| `llama_server_path` | Path to llama-server binary | (required) |
| `models.<name>.hf_repo` | HuggingFace model repository | — |
| `default_model` | Model to use by default | `qwen3-30b` |
| `server.host` | Server bind address | `127.0.0.1` (enforced) |
| `server.port` | Server port | `8787` |
| `server.ctx_size` | Context size (0 = auto) | `0` |
| `server.extra_args` | Additional llama-server flags | `["--jinja", "-ub", "2048", "-b", "2048", "--no-webui", "--no-slots"]` |
| `system_prompt_file` | Path to system prompt | `system-prompt.md` |
| `conversations_dir` | Where to save conversations | `conversations` |
| `state_dir` | Runtime state directory | `~/.local/state/llm-workflow` |

### Adding models

Add entries under `models` in `config.yaml`:

```yaml
models:
  my-model:
    hf_repo: "username/model-name-GGUF"
```

> **Note:** The HuggingFace repo must contain GGUF-format models. Use the `-GGUF` suffixed repo (e.g., `Qwen/Qwen3-Coder-Next-GGUF`, not `Qwen/Qwen3-Coder-Next`).

Preconfigured models:

| Name | Repo | Notes |
|------|------|-------|
| `qwen3-30b` | `unsloth/Qwen3-30B-A3B-GGUF` | Default — fast MoE (30B, 3B active) |
| `qwen3-coder` | `Qwen/Qwen3-Coder-Next-GGUF` | Coding focus (80B MoE, large) |
| `gpt-oss-120b` | `ggml-org/gpt-oss-120b-GGUF` | Best quality (reasoning model) |
| `gpt-oss-20b` | `ggml-org/gpt-oss-20b-GGUF` | Faster alternative |

Then start with: `llm server start my-model`

### Alfred workflow settings

In Alfred Preferences → Workflows → LLM Chat → Configure:

| Setting | Description | Default |
|---------|-------------|---------|
| LLM Workflow Directory | Path to this project | `~/repositories/llm-workflow` |
| Server Host | llama-server host | `127.0.0.1` |
| Server Port | llama-server port | `8787` |
| Max Context Messages | Conversation history limit | `20` |
| Connection Timeout | Stall detection timeout (seconds) | `60` |

## Security

This project implements a defense-in-depth security model:

- **Localhost only**: Server is hardcoded to bind to `127.0.0.1` — non-loopback addresses are rejected
- **API key authentication**: Auto-generated key required even for local access
- **No code execution**: LLM output is never executed — display only
- **Input sanitization**: All user input is JSON-serialized, never interpolated into shell commands
- **No root**: Scripts refuse to run as root
- **File permissions**: Conversations and API keys stored with `600` (owner-only) permissions
- **Blocked flags**: Dangerous server flags (`--slot-save-path`, `--media-path`, `--path`) are blocked

> **⚠️ Data at rest**: Conversations are stored in **plaintext**. Do not paste API keys, passwords, or secrets into queries.

See [docs/SECURITY.md](docs/SECURITY.md) for the full threat model.

## Testing

See [docs/TESTING.md](docs/TESTING.md) for detailed verification steps.

Run the full automated test suite:

```bash
# With server already running
./test.sh

# Auto-start server, test, then stop
./test.sh --with-server

# Run a specific layer (1-5)
./test.sh --layer 3
```

## Architecture

See [docs/PLAN.md](docs/PLAN.md) for the full design document.

```
┌─────────┐     ┌──────────────┐     ┌──────────────┐
│  Alfred  │────▶│   llm-chat   │────▶│              │
│ (keyword)│     │   (JXA)      │     │ llama-server │
└─────────┘     └──────────────┘     │  :8787       │
                                      │  (OpenAI API)│
┌─────────┐     ┌──────────────┐     │              │
│   CLI   │────▶│     llm      │────▶│              │
│ terminal│     │   (bash)     │     └──────────────┘
└─────────┘     └──────────────┘
```

## File Layout

```
~/repositories/llm-workflow/
├── docs/PLAN.md          # Architecture & design
├── docs/SECURITY.md      # Threat model
├── docs/TESTING.md       # Testing guide
├── README.md             # This file
├── config.yaml           # Configuration
├── system-prompt.md      # System prompt
├── llm                   # CLI script
├── llm_server.sh         # Server management
├── conversations/        # Saved conversations
└── alfred/LLM.alfredworkflow/
    ├── info.plist        # Alfred workflow definition
    └── llm-chat          # JXA chat script
```

## Acknowledgments

The Alfred workflow's JXA script (`llm-chat`) is adapted from [alfredapp/openai-workflow](https://github.com/alfredapp/openai-workflow) by Running with Crayons Ltd, used under the [BSD 3-Clause License](NOTICE).

## License

This project is licensed under the [MIT License](LICENSE). See [NOTICE](NOTICE) for third-party attributions.
