# Architecture

## Module map

```
exe/slack-tidy, bin/slack-tidy        entry points
lib/slack_tidy/
  cli.rb, cli/*.rb                    Thor commands; thin: build a Context, call a Commands object, map errors to exit codes
  context.rb                          one run: config, logger, flags, run id, client, capabilities, store, audit log, prompts
  config.rb                           defaults < file < env (SLACK_TIDY_*) < CLI flags; validation
  http.rb                             the only HTTP layer: proxy, CA, retry, dry-run guard, request logging
  redactor.rb, logger.rb              secret masking, stderr logging
  cache.rb, store.rb, models.rb       SQLite schema, typed reads/writes, Channel/Activity/Warning structs
  audit_log.rb, safety_gate.rb        audit.jsonl; the gate every Slack write passes through
  capabilities.rb, capability_report.rb   probing and the capability header/matrix
  exclusions.rb, command_support.rb, progress.rb, summary.rb
  slack/    client, tokens, admin-style calls, inventory, history, analytics, discovery, classifier, messages
  archive/  scanner, rules, planner, keep_signal, warning_message, warner, applier, report_builder, commands
  cleanup/  rules/, scanner, planner (+ report builder), exporter, applier, commands
  merge/    sampler, scanner, profiler, pairing, clustering, judge, planner, report_builder, commands
  llm.rb, llm/   provider selection, Client (retry + validation), Anthropic, Bedrock, Null, Schema
  report/   rows, meta, table/merge_table/json renderers, html_renderer, svg, output, templates/*.erb|css|js
```

## Data flow per group

**Archive**: `scan` lists channels (`Inventory`), saves them, resolves activity per channel (`Scanner#resolve_activity`), and, for stale channels, finds existing warnings in Slack history. `plan` turns cached rows into buckets (`Planner`), checking keep signals live for channels past their grace period. `warn` posts warnings (`Warner`). `apply` acknowledges keep signals and archives (`Applier`). Each step goes `Commands -> (ensure_scan) -> Planner -> SafetyGate -> Slack`.

**Merge**: `Merge.eligible_channels` (cached inventory minus excluded and archive candidates) -> `Scanner` (members, sample hash) -> `Profiler` (LLM fast tier, cached) -> `Pairing` (code only) -> `Clustering` -> `Judge` (LLM smart tier) -> `ReportBuilder`. Message samples exist only in memory.

**Cleanup**: `Scanner` saves the inventory with member counts. `Planner` runs the enabled rules over the cached snapshot. `Applier` exports, then deletes through the gate.

**Reports**: every plan produces one plain hash (`group`, `buckets` or `clusters`, `notes`, `capabilities`, ...). The table, JSON and HTML renderers all read that hash, so they never disagree.

## Capability and strategy pattern

`Capabilities.probe` runs once per run: `auth.test` per token role, the analytics metadata call, the Discovery listing call, and the LLM status. Each entry is `available`, `missing` (reason and fix) or `error`. Features resolve an ordered list of strategies and use the first one that works, noting the `source`. A strategy that raises `Slack::ApiError#unavailable?` passes control to the next one. If none works the data is "unknown", and unknown activity is never acted on. The exit code is 2 when a capability that matters for the command is not available.

## State in Slack

A warning is a message from the bot with `metadata.event_type = slack_tidy_archive_warning` (payload: version, `warned_at`, `archive_after`, rule, run id) and a hidden marker `‹slack-tidy:warning:v1›` in its text as a fallback. A keep acknowledgement is a thread reply with `slack_tidy_archive_kept` metadata. `archive scan` reads these back, so any machine sees the same state. The cache holds a copy for speed, and clearing it is safe.

## Safety

- `SafetyGate#write` is the only path for Slack writes: exclusions, `--limit`, dry-run (audited but not sent) and the audit log.
- `HTTP::DryRunGuard` blocks every non-read Slack method in dry-run mode, as a second line of defense.
- `Archive::Applier#guard!` re-checks that the entry was warned, the grace period is over and no keep was recorded.
- `cleanup apply` never preselects, needs the typed phrase (or `--from`), exports first, and only deletes current candidates.

## Cache schema

SQLite at `<data_dir>/cache.sqlite3`. Every row carries `scanned_at` and `source`. A schema version mismatch drops and rebuilds the cache.

| Table | Content |
|---|---|
| `meta` | `schema_version`, scan start/finish times and notes per scan |
| `runs` | Run metadata (reserved) |
| `channels` | Inventory: id, name, visibility, flags, created, member count, topic, purpose, bot membership |
| `members` | Channel members, where readable |
| `activity` | Last message, human and bot times, counts, `unknown` and `human_unknown` flags, bot names |
| `analytics_days` | Downloaded analytics day files, by date |
| `warnings` | Copy of warnings found or posted: message ts, `warned_at`, `archive_after`, rule, run id, `kept_at` |
| `llm_profiles` | Profiles keyed by `(channel_id, last_message_ts, prompt_version)` |
| `merge_samples` | Sample hash, last message ts, weekly counts, optionally the messages |
| `scan_state` | Channels finished per scan, for resuming |

## Files outside the cache

`<data_dir>/audit.jsonl`: one JSON line per write (`warn`, `keep_ack`, `archive`, `delete`, `invite_bot`, `post_summary`) with timestamp, run id, channel, result and the dry-run flag. Reports and exports go to `reports_dir` and `exports_dir`.

## Known gaps (v1)

Everything in `BUILD.md` is implemented except the items below.

- **Never run against real services.** Slack, Discovery, Anthropic and Bedrock were exercised only through WebMock fakes. Verify with `slack-tidy doctor` and `archive plan --dry-run` on your own workspace first.
- **`TODO(verify)` API details**: Discovery method names, parameters and the thread-replies method (`slack/discovery.rb`); the meaning of analytics `date_last_active` (`slack/analytics.rb`); `admin.conversations.search` parameters (`slack/inventory.rb`); `admin.conversations.invite` and `admin.conversations.delete` parameters (`archive/warner.rb`, `cleanup/applier.rb`).
- **Sequential Slack calls.** Scans make one request at a time, which satisfies the Tier 2 limit of 1. `http.tier2_concurrency` and `http.tier3_concurrency` are reserved and not used yet. Only LLM calls run in parallel (`llm.concurrency`).
- **Merge sparklines show sampled messages.** The weekly counts come from the message sample (at most `merge.sample_messages`), not from full channel history.
- **Analytics bot-only detection** needs `analytics.lookback_days >= archive.human_inactive_days`; otherwise it falls back to message history, and without history the channel is never called bot-only.
- **Zero-member rule** trusts the member count from the inventory and does not re-read the member list before listing a candidate.
- **`runs` table** is created but not used yet.
- **Docker image** was written but `docker build` could not be run in the development environment (no Docker available). CI runs rubocop and rspec only.
- **No git history.** The workspace was not a git repository, so the phases were not committed.
