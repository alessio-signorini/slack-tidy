# Commands

```
slack-tidy doctor
slack-tidy archive  scan | plan | warn | apply
slack-tidy merge    scan | plan | warn | apply
slack-tidy cleanup  scan | plan | apply
slack-tidy cache    info | clear
slack-tidy version
slack-tidy help [COMMAND]
```

Run from the repo with `bin/slack-tidy`, or `slack-tidy` inside the container image. `slack-tidy help <group> <command>` shows examples.

Global flags go **after** the command: `slack-tidy archive plan --dry-run`.

## Global flags

| Flag | Meaning |
|---|---|
| `--config PATH` | Config file (default `./slack-tidy.yml`, then `$SLACK_TIDY_CONFIG`) |
| `--dry-run` | No writes to Slack. Write commands print exactly what they would do. Every Slack write method is also blocked at the HTTP layer. |
| `--yes` | Skip interactive confirmations. Never skips the typed confirmation of `cleanup apply` unless `--from` is also given. |
| `--json` | Machine-readable output on stdout. Human text goes to stderr. |
| `--post-summary CHANNEL` | After the command, post a short summary to this channel (name from the cache, or ID). Off by default. |
| `--max-age DURATION` | Max age of cached scan data before an automatic rescan (default `24h`) |
| `--refresh` | Force a rescan |
| `--no-auto` | Do not run prerequisite steps automatically. Fail with a hint instead. |
| `--limit N` | Max write actions this run (default `archive.max_actions_per_run`) |
| `--only PATTERN` / `--exclude PATTERN` | Extra glob filters on channel names for this run (not applied while scanning, so the cache stays complete) |
| `--verbose` / `--quiet` | Debug logging with stack traces / errors only |
| `--no-color` | Plain output. `NO_COLOR` is honored too. |

`plan` commands also take `--format table|json|html|all` (default `all`: table plus an HTML file), `--output PATH` (default `<reports_dir>/<group>-<timestamp>.html`) and `--open`.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Success, full capabilities |
| 1 | Error |
| 2 | Success but degraded (missing permissions or LLM, partial data) |
| 3 | Configuration error (including no credentials) |
| 4 | Aborted by the user |

Errors print one line plus a hint. Stack traces appear only with `--verbose`.

## `doctor`

Checks tokens, scopes, proxies and the LLM, and prints the capability matrix and the effective configuration. See [permissions.md](permissions.md) for sample output.

## `archive`

| Command | What it does |
|---|---|
| `scan` | Inventory plus activity into the cache. Resumes an interrupted scan within `--max-age`. Also finds warnings already posted in Slack. |
| `plan` | Auto-scans if stale, then shows the buckets (table and/or HTML report). Checks keep signals live for channels past their grace period. Writes nothing. |
| `warn` | Posts a warning to each "will be warned" channel. Asks `Proceed with N actions? (y/N)`. |
| `apply` | Acknowledges keep signals (thread reply) and archives warned channels past the grace period with a verified absence of keep signals. |

Extra flag for `plan` and `warn`: `--include-bot-only`.

Sample `archive plan --format table`:

```
Archive plan  (2026-11-30T23:07:06Z)

Ready to archive (1)
 Channel          Members   Created      Last activity   Last human   Source                    Detail
 # warned-stale   2         2025-04-09   2026-05-14      2026-05-14   admin.analytics.getFile   grace period over, no keep signal

In grace period (1)
 # grace-stale    2         2025-04-09   2026-05-14      2026-05-14   admin.analytics.getFile   archives in 4 day(s)

Will be warned (2)
 🔒 secret-old    2         2024-12-30   2026-03-25      2026-03-25   discovery                 no activity
 # old-project    2         2025-07-18   2026-05-14      2026-05-14   admin.analytics.getFile   no activity

Bot-only (suggested) (1)
 # bot-feed       1         2025-10-26   2026-11-29      2026-07-03   discovery                 no human messages for 90+ days

Kept (cooldown) (1) | Cannot act (1) | Excluded (4)  ...
```

Buckets, most actionable first: Ready to archive, In grace period, Will be warned, Bot-only, Kept, Cannot act (with the reason), Excluded (with the reason).

How it works:

1. `warn` posts a top-level message with Slack message metadata (`slack_tidy_archive_warning`) and a hidden marker. **State lives in Slack**, so it works from any machine.
2. `apply` skips a channel until `archive_after`. A **keep signal** is a human reaction on the warning, a human reply in its thread, or a human message in the channel after the warning. Keep signal: slack-tidy replies "Thanks, keeping this channel" and does not warn again for `archive.keep_cooldown_days`. No keep signal and verified: archive. Not verifiable: skipped and listed as "cannot verify".
3. A channel that slack-tidy did not warn is never archived.

## `merge`

| Command | What it does |
|---|---|
| `scan` | Eligible channels (not archive candidates, not excluded), their members, and a hash of a message sample. |
| `plan` | Auto-scans, profiles channels with the fast model, pairs and clusters them, and judges each cluster with the smart model. Falls back to heuristics when no LLM is configured (banner, exit 2). |
| `warn`, `apply` | Not enabled in this version. Print a notice and exit 0. |

`plan` prints the estimated token count first and asks to continue above `llm.confirm_above_tokens` (unless `--yes`), and prints the actual usage at the end. See [llm.md](llm.md).

## `cleanup`

| Command | What it does |
|---|---|
| `scan` | Inventory with member counts, then counts the candidates. |
| `plan` | Lists the candidates (v1 rule: `zero_member_private`) and the excluded channels. |
| `apply` | Interactive multi-select (nothing preselected), then type `delete N channels` to confirm, export each channel to JSON, delete. |

`cleanup apply` flags:

- `--from FILE.csv`: delete only IDs that are in the file **and** are current candidates. Others are reported as "not a candidate, skipped". Takes the first column, or a `channel_id`/`id` column. The HTML report's **Copy IDs** button produces a compatible CSV.
- `--export-dir PATH`: where exports go (default `exports_dir`).
- `--skip-export`: delete even if the export fails. Without it, a failed export skips the delete.

Deleting needs the admin token with `admin.conversations:write`; without it the command refuses and says why.

## `cache`

`cache info` shows the location, size, schema version and row counts. `cache clear` wipes it after a confirmation (`--yes` skips). The cache is disposable: state of record lives in Slack.

## Data directory

`SLACK_TIDY_DATA_DIR` (`./.slack-tidy/` locally, `/data` in the container) holds `cache.sqlite3` and `audit.jsonl`. The audit log has one line per write (`warn`, `keep_ack`, `archive`, `delete`, `invite_bot`, `post_summary`) with timestamp, run ID, channel, result and a dry-run flag.
