# slack-tidy

A Ruby CLI that finds and archives stale Slack channels, suggests channel merges with an LLM, and cleans up empty private channels.

- **Archive**: warn stale channels, then archive them after a grace period unless a human reacts or replies.
- **Merge**: spot overlapping or misnamed channels and get a clear report (merges are suggestions only).
- **Cleanup**: list deletion candidates (empty private channels first) and delete only after human review.

## Quick start

1. Open the folder in VS Code and run **Dev Containers: Reopen in Container**.
2. Put your tokens in `.env` (see [.env.example](.env.example) and [docs/slack-app-setup.md](docs/slack-app-setup.md)).
3. Run:

```sh
bin/slack-tidy doctor                      # what can this setup do?
bin/slack-tidy archive plan --dry-run      # what would be warned and archived?
```

## Commands

```
slack-tidy doctor
slack-tidy archive  scan | plan | warn | apply
slack-tidy merge    scan | plan | warn | apply     # warn/apply are v2 stubs
slack-tidy cleanup  scan | plan | apply
slack-tidy cache    info | clear
slack-tidy version
```

Run `slack-tidy help <command>` for examples. Exit codes: 0 ok, 1 error, 2 degraded, 3 config error, 4 aborted.

## Documentation

- [Slack app setup](docs/slack-app-setup.md) and [permissions](docs/permissions.md)
- [Configuration](docs/configuration.md) and [commands](docs/commands.md)
- [Proxy and credentials](docs/proxy.md) and [LLM](docs/llm.md)
- [Deployment](docs/deployment.md), [development](docs/development.md) and [architecture](docs/architecture.md)

## Safety

- Nothing is written without a plan and a confirmation (or `--yes`). `--dry-run` blocks every Slack write.
- Only channels slack-tidy warned are archived, after the grace period and a verified absence of keep signals.
- Deleting asks you to type a confirmation, exports each channel first, and is never preselected.

## License

[MIT](LICENSE)
