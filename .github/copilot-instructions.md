# Instructions for AI sessions

slack-tidy is a Ruby 3.4 CLI that archives stale Slack channels, suggests merges and cleans up empty private channels. The build specification is [BUILD.md](../BUILD.md); the design is in [docs/architecture.md](../docs/architecture.md).

## Conventions

- Plain Ruby, small objects, no metaprogramming tricks. No Rails and no ActiveRecord (SQLite through `Cache` and `Store`).
- `# frozen_string_literal: true`, double-quoted strings, rubocop clean (`bundle exec rubocop`).
- Never hardcode a company name, workspace, channel or token anywhere. Do not add dependencies beyond the ones in `BUILD.md` §3 without a clear need.
- Comment only what needs it.

## Rules that must hold

- **One HTTP layer.** All outbound HTTP uses `SlackTidy::HTTP.connection`. Never use `Net::HTTP` or another client. Never log tokens, auth headers, signatures or bodies.
- **Every Slack write goes through `SafetyGate#write`** (dry-run, `--limit`, exclusions, audit log). New read-only Slack methods go in `HTTP::SLACK_READ_METHODS`, otherwise dry-run treats them as writes.
- **Every data need goes through strategies with capability checks.** Try the strategies in order, treat `Slack::ApiError#unavailable?` as "next strategy", record the `source`, and degrade instead of crashing. Unknown activity is never acted on.
- **State lives in Slack**, not in the cache. The cache is disposable.
- Only channels slack-tidy warned are archived; `cleanup apply` never preselects and only deletes current candidates.
- Guesses about Slack, Discovery, Anthropic or AWS APIs go behind a constant marked `TODO(verify)`.

## Tests

- Tests are required for new cleanup rules and new strategies, for each permission profile they affect (`FakeSlack` profiles `:bot_only`, `:bot_admin`, `:full`).
- HTTP is stubbed with WebMock; no real network. Use `FakeLLM` for LLM behavior.
- Run `bundle exec rspec` and `bundle exec rubocop` before finishing.
- Update the docs your change touches (`docs/` and, when behavior changes, `slack-tidy.example.yml`).

See [docs/development.md](../docs/development.md) for how to add a cleanup rule or a data-source strategy.
