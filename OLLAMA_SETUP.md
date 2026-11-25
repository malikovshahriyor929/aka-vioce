# Setting Up The AI Brain (Ollama)

VoicePilot Mac understands a fixed set of fast commands out of the box. With Ollama connected, it also handles free-form commands ("open Chrome and search for flights to Tashkent") in English and Uzbek. Everything can run fully on your Mac; Ollama Cloud is optional.

## 1. Install Ollama

1. Download Ollama for macOS from <https://ollama.com/download>.
2. Move it to Applications and open it once. It runs in the menu bar and starts the local server automatically.

Verify it is running:

```bash
curl -s http://127.0.0.1:11434/api/version
```

## 2. Get A Model

Local model (recommended, runs fully on your Mac):

```bash
ollama pull gpt-oss:20b
```

`gpt-oss:20b` needs roughly 16 GB of RAM. On Macs with 8 GB, use a smaller model instead:

```bash
ollama pull llama3.2:3b
```

Optional — Ollama Cloud (bigger model, needs an ollama.com account):

```bash
ollama signin
```

The cloud model used by default is `gpt-oss:120b-cloud`, which works on a free account. Some cloud models (for example `qwen3.5:397b-cloud`) require a paid subscription and return an error until you upgrade.

## 3. Configure VoicePilot Mac

Open VoicePilot Mac -> Settings -> the AI brain section:

- **Use AI for commands the fast parser does not know**: keep enabled.
- **Mode**: `Local only` for full privacy, `Local, then Ollama Cloud` for the best results with a fallback, or `Ollama Cloud only`.
- **Ollama endpoint**: leave as `http://127.0.0.1:11434`.
- **Local model**: `gpt-oss:20b` (or the model you pulled, e.g. `llama3.2:3b`).
- **Cloud model**: `gpt-oss:120b-cloud`.

Click **Test AI connection**. Both configured backends should report success.

## Privacy

- In `Local only` mode, your voice transcripts never leave your Mac.
- Cloud modes send the command text (not audio) to ollama.com through your local Ollama app.
- Typed text and email contents are not persisted by VoicePilot's local memory.

## Troubleshooting

**"Cannot reach Ollama"**: the Ollama app is not running. Open it from Applications, then test again.

**First AI command takes many seconds**: the local model is loading into memory. Later commands are fast. Smaller models load faster.

**HTTP 403 / "this model requires a subscription"**: that cloud model is not included in your ollama.com plan. Use `gpt-oss:120b-cloud` or upgrade your account.

**"AI plan rejected: model did not return the required JSON schema"**: the chosen model cannot follow the app's structured output contract. Use the recommended models above (`gpt-oss:20b`, `llama3.2:3b`, or `gpt-oss:120b-cloud`).

**Model not found**: pull it first (`ollama pull <name>`) and make sure the name in Settings matches `ollama list` exactly, including the tag.
