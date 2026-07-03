# Future Local AI Integration

This phase intentionally does not connect to Ollama, a local model, a cloud model, or an agent runtime.

Future integration should keep this boundary:

- A local provider, such as Ollama, receives natural language text.
- The provider returns structured `ActionPlan` JSON.
- The app validates that plan.
- Only `CommandRouter` executes approved actions.
- The model never directly controls mouse, keyboard, files, apps, or system settings.

The executor must remain rule-based and safety checked. Any destructive or ambiguous action should require confirmation or be rejected.

Suggested future JSON shape:

```json
{
  "summary": "Open Safari and search for artificial intelligence",
  "requiresConfirmation": false,
  "steps": [
    { "kind": "openApp", "value": "Safari" },
    { "kind": "search", "value": "artificial intelligence" }
  ]
}
```

`LocalModelProvider` currently throws `notImplemented`. Do not wire it into app execution until a later phase explicitly adds local AI support.
