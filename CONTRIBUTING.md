# Contributing

Agent Bending is a local Mac app, so changes should work without an account or cloud service. Keep camera frames and gesture recordings out of commits. Use your own settings file for testing; it lives in `~/Library/Application Support/AgentBending/settings.json`.

Before opening a pull request, run:

```bash
bash scripts/test-core.sh
swift build -c release
```

For matcher changes, add a test that checks the behavior a person would notice, such as a held pose firing once or a short movement matching without quiet lead-in. For UI or camera changes, describe what you checked on a Mac and what still needs hands-on testing. Please keep example gestures and docs useful to someone with a different set of apps and shortcuts.

If a change affects permissions, stored recordings, or simulated keyboard input, explain that in the pull request.
