# slack-tidy — Build Specification

You are building `slack-tidy`, a Ruby CLI that finds and archives stale Slack channels, suggests channel merges using an LLM, and cleans up empty private channels.

Read this whole file before starting. Build in the phases at the end. **Phase 0 ends with a hard stop.** Ask the user to reopen VS Code in the dev container before you continue.

---

## 1. Goals

1. Inventory every channel in a Slack workspace or Enterprise org (public and private) with activity statistics.
2. **Archive**: warn stale channels, then archive them after a grace period unless a human reacts or replies.
3. **Merge**: use an LLM to find overlapping or misused channels and present merge suggestions in a clear report.
4. **Cleanup**: find channels that should be deleted (starting with zero-member private channels). Delete only after human review.
5. Run manually from a dev container or any container, on demand (weekly or monthly). No server, no inbound network.
6. Work with partial permissions. Detect what is available, warn about what is missing, and do as much as possible.
7. All outbound HTTP supports an HTTP/HTTPS proxy, including proxies that inject credentials.

## 2. Non-goals (v1)

- No interactive Slack buttons, no Events API, no Socket Mode, no inbound HTTP.
- No automatic merges. `merge warn` and `merge apply` are stubs in v1.
- No moving message history between channels (Slack does not support it).
- No web UI. The output is the terminal plus a self-contained HTML report.
- Not tied to any company. No company names in code, docs or defaults.

---

## 3. Tech stack

| Concern | Choice |
|---|---|
| Language | Ruby 3.4 (latest stable 3.x available in the dev container image) |
| CLI framework | `thor` |
| Terminal UI | `tty-prompt`, `tty-table`, `tty-progressbar`, `tty-spinner`, `pastel` |
| HTTP | `faraday` with `faraday-retry` and the `net_http` adapter. One shared HTTP layer for Slack, Anthropic and Bedrock. |
| AWS signing | `aws-sigv4`, plus `aws-sdk-core` for the standard credential chain only (no `aws-sdk-bedrockruntime`, so every call stays on the shared HTTP layer) |
| Cache | SQLite via `sqlite3` gem, with a thin hand-written data layer (no Rails, no ActiveRecord) |
| Config | YAML file + env vars + CLI flags |
| Templates | ERB for the HTML report |
| Tests | `rspec`, `webmock` |
| Lint | `rubocop` (default config + `rubocop-rspec`) |

Packaging: a gem-style layout with `exe/slack-tidy`, run through `bundle exec exe/slack-tidy` or `bin/slack-tidy`. Do not publish to RubyGems.

---

## 4. Command structure

```
slack-tidy doctor                      # check connectivity, proxy, tokens, scopes, LLM; print capability matrix

slack-tidy archive scan                # inventory + activity → cache
slack-tidy archive plan                # auto-scan if stale → terminal table + HTML report
slack-tidy archive warn                # post warning messages to candidates
slack-tidy archive apply               # archive warned channels past the grace period with no keep signal

slack-tidy merge scan                  # inventory + members + message samples → cache
slack-tidy merge plan                  # auto-scan + LLM analysis if stale → terminal table + HTML report
slack-tidy merge warn                  # v2 stub: prints "not enabled in this version", exit 0
slack-tidy merge apply                 # v2 stub: prints "not enabled in this version", exit 0

slack-tidy cleanup scan                # find deletion candidates (v1 rule: zero-member private channels)
slack-tidy cleanup plan                # terminal table + HTML report
slack-tidy cleanup apply               # interactive multi-select → type-to-confirm → JSON export → delete

slack-tidy cache info | clear          # show or wipe the local cache
slack-tidy version
```

### Global flags

| Flag | Meaning |
|---|---|
| `--config PATH` | Config file (default `./slack-tidy.yml`, then `$SLACK_TIDY_CONFIG`) |
| `--dry-run` | No writes to Slack. Write commands print exactly what they would do. |
| `--yes` | Skip interactive confirmations (for non-interactive runs). Never skips `cleanup apply` confirmation unless `--from` is also given. |
| `--json` | Machine-readable output on stdout. Human logs go to stderr. |
| `--post-summary CHANNEL` | After the command, post a short summary to this channel (name or ID). Off by default. |
| `--max-age DURATION` | Max age of cached scan data before auto-rescan (default `24h`). |
| `--refresh` | Force a rescan. |
| `--no-auto` | Do not auto-run prerequisite steps. Fail with a hint instead. |
| `--limit N` | Max write actions this run (default from config, `50`). |
| `--only PATTERN` / `--exclude PATTERN` | Extra glob filters on channel names for this run. |
| `--verbose` / `--quiet` | Log level. |
| `--no-color` | Plain output. Also honor `NO_COLOR`. |

### `plan` flags

`--format table|json|html|all` (default `all`: table on the terminal plus the HTML file), `--output PATH` (default `./reports/<group>-<timestamp>.html`), `--open` (open the HTML with the OS opener if one exists).

### `cleanup apply` flags

`--from FILE.csv` (channel IDs to delete, non-interactive), `--export-dir PATH` (default `./exports`).

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Success, full capabilities |
| 1 | Error |
| 2 | Success but degraded (missing permissions or LLM, partial data) |
| 3 | Configuration error |
| 4 | Aborted by user |

### CLI UX requirements

- Every command prints a short **capabilities header**: green ✓ / yellow ⚠ per capability that matters for that command, with one line explaining what is missing and the scope or setting that would fix it.
- Write commands use a **plan → confirm → apply** flow. Print the table of actions, ask `Proceed with N actions? (y/N)` unless `--yes` or `--dry-run`.
- Progress bars for scans. Respect rate limits visibly ("waiting 30s for Slack rate limit").
- Tables are sorted by most actionable first and truncate long text cleanly. The `--json` output is complete.
- Errors are one line plus a hint. Stack traces only with `--verbose`.
- `slack-tidy help <command>` shows examples for each command.

---

## 5. Slack access model

### 5.1 Tokens (all optional)

| Env var | Token | Used for |
|---|---|---|
| `SLACK_BOT_TOKEN` | Bot token (`xoxb-`) | Posting warnings, reading channels the bot is in, `conversations.*` fallbacks |
| `SLACK_ADMIN_TOKEN` | User token (`xoxp-`) of an org/workspace admin or owner, from the same app install | `admin.*` methods: org-wide listing, archive, delete, invite, analytics |
| `SLACK_DISCOVERY_TOKEN` | Discovery API token (Enterprise only, must be enabled by Slack for the org) | Reading message history in any channel, including private |

If none is set and `SLACK_CREDENTIALS_VIA_PROXY` is not true, `doctor` fails with exit 3.

### 5.2 Credentials through a proxy

If `SLACK_CREDENTIALS_VIA_PROXY=true`:

- Send no `Authorization` header.
- Add the header `X-Slack-Tidy-Token-Role: bot|admin|discovery` to each request so the proxy knows which credential to inject.
- Treat each role as available only if `SLACK_TOKEN_ROLES` lists it (comma-separated, default `bot,admin,discovery`). Confirm each one with the `doctor` probe.

Document this header contract in `docs/proxy.md`.

### 5.3 Capability detection

Build a `Capabilities` object once per run, cached in memory, by probing:

1. `auth.test` per available token role: record team/enterprise IDs, user/bot ID, and the scopes from the `x-oauth-scopes` response header.
2. Is this an Enterprise org? (`enterprise_id` present in the `auth.test` response.)
3. Analytics: call `admin.analytics.getFile` with `type=public_channel&metadata_only=true`. Record success or the error code.
4. Discovery: call the cheapest Discovery listing method with `limit=1`. Record success or the error code.
5. LLM provider (see §8).

Each capability is `available`, `missing` (with the reason and fix) or `error` (with the message). Every feature checks capabilities and degrades as in §5.4. Never crash because a permission is missing.

### 5.4 Methods, scopes and fallbacks

Implement each data need as an ordered list of strategies. Use the first one that is available. Record which source each value came from (`source` field) and show it in reports.

| Need | Strategy 1 | Strategy 2 | Strategy 3 | Degraded behavior |
|---|---|---|---|---|
| List all channels (incl. private) | `admin.conversations.search` (admin token, `admin.conversations:read`) | `conversations.list` with `types=public_channel,private_channel` (bot: `channels:read`, `groups:read`; private channels only where the bot is a member) | — | Warn: "private channels limited to N where the bot is a member" |
| Channel members | `conversations.members` (bot, works for public; private needs membership) | Discovery API member listing if available | `admin.conversations.search` `member_count` only | Member overlap uses counts only, or is marked "unknown" |
| Last activity (public) | `admin.analytics.getFile type=public_channel` daily files (`date_last_active`, `messages_posted_count`, `messages_posted_by_members_count`) | Discovery history | `conversations.history` (`channels:history`, bot must be a member) | Mark activity "unknown". Never auto-warn a channel with unknown activity. |
| Last activity (private) | Discovery history | `conversations.history` (`groups:history`, bot must be a member) | — | Same as above |
| Human vs bot split | Message-level classification (§6.2) | Analytics: bot messages = `messages_posted_count − messages_posted_by_members_count` | — | Treat as "any activity" |
| Message samples (merge) | Discovery history | `conversations.history` where readable | — | Profile from name/topic/purpose only, flagged `low_evidence` |
| Post warning | `chat.postMessage` (bot, `chat:write`; `chat:write.public` for public channels the bot is not in) | For private channels: add the bot first with `admin.conversations.invite` (admin, `admin.conversations:write`) if `archive.invite_bot_to_private: true` | — | Skip the channel. List it as "cannot warn". |
| Read warning replies/reactions | `conversations.replies` + `reactions.get` (`reactions:read`) | Discovery history / thread replies | — | Do not archive. List as "cannot verify keep signal". |
| Archive | `admin.conversations.archive` (admin) | `conversations.archive` (bot, `channels:manage` / `groups:write`, must be a member) | — | Skip. List as "cannot archive". |
| Delete | `admin.conversations.delete` (admin, `admin.conversations:write`) | — | — | `cleanup apply` refuses and explains |
| Post summary | `chat.postMessage` (bot) | — | — | Warn and continue |

**Analytics notes.** The analytics file covers public channels only and is generated daily for a given `date`. To compute the last activity date and the bot share over N days, fetch the most recent available daily file and use `date_last_active`. Optionally aggregate the last `analytics.lookback_days` (default 30) files for message counts. Cache downloaded files by date.

**Discovery API notes.** The Discovery API is Enterprise-only, enabled by Slack on request, and its documentation is given to the org when it is enabled. Implement it behind a `Slack::Discovery` adapter with methods `list_conversations`, `history(channel, oldest:, latest:, limit:)`, `replies(channel, ts)`, `members(channel)`. Put the exact method names in one constants file and add a `TODO(verify)` comment so the user can check them against their docs. Discovery may return deleted or edited message versions; ignore deleted ones.

**Rate limits.** Honor `Retry-After` on HTTP 429. Retry with exponential backoff and jitter on 5xx and network errors (max 5 attempts). Use per-method concurrency of 1 for Tier 2 methods and up to 3 for Tier 3+. Make this configurable.

**Pagination.** Always follow `response_metadata.next_cursor`.

**Resumability.** Scans write per-channel results to the cache as they go. An interrupted scan picks up where it stopped if run again within `--max-age`.

### 5.5 Slack app manifest

Ship `slack-app-manifest.yml` with:

- Bot scopes: `channels:read`, `groups:read`, `channels:history`, `groups:history`, `chat:write`, `chat:write.public`, `reactions:read`, `channels:manage`, `groups:write`
- User scopes: `admin.conversations:read`, `admin.conversations:write`, `admin.analytics:read`
- No event subscriptions, interactivity or socket mode
- Org-wide deployment enabled (for Enterprise)

`docs/slack-app-setup.md` explains:

- creating the app from the manifest
- installing at org level on Enterprise, or at workspace level otherwise
- which token is which
- requesting the Discovery API
- a scope → feature table
- that **every scope is optional**, and what you lose without each one

---

## 6. Archive

### 6.1 Rules (all configurable)

| Setting | Default | Meaning |
|---|---|---|
| `archive.inactive_days` | 90 | No messages of any kind (human or bot) for this many days → **auto** candidate (gets warned) |
| `archive.human_inactive_days` | 90 | No human messages for this many days but bot activity → **bot-only** bucket (listed as a suggestion, not warned unless `archive.warn_bot_only: true` or `--include-bot-only`) |
| `archive.grace_days` | 7 | Days between warning and archive |
| `archive.keep_cooldown_days` | 90 | After a keep signal, do not warn again for this many days |
| `archive.min_channel_age_days` | 30 | Never warn channels younger than this |
| `archive.invite_bot_to_private` | false | Allow adding the bot to private channels to warn them |
| `archive.max_actions_per_run` | 50 | Cap on warnings or archives per run |

### 6.2 What counts as activity

- **Ignored** (not activity): message subtypes `channel_join`, `channel_leave`, `channel_topic`, `channel_purpose`, `channel_name`, `channel_archive`, `channel_unarchive`, `pinned_item`, `unpinned_item`, and every message posted by slack-tidy itself.
- **Human message**: has `user`, no `bot_id`, subtype is null or one of `thread_broadcast`, `file_share`, `me_message`.
- **Bot message**: has `bot_id` or subtype `bot_message`, and was not posted by slack-tidy.
- Thread replies count as activity. Use `latest_reply` from parent messages where available.

### 6.3 Exclusions

Config `exclusions` (applied to all three groups):

```yaml
exclusions:
  general_channel: true          # the workspace default channel
  shared_externally: true        # Slack Connect channels
  names: ["announce-*", "it-*", "legal-*", "hr-*"]
  ids: []
  min_members: null              # e.g. 500 → never touch channels this large
```

Excluded channels show in reports with the reason and are never written to.

### 6.4 Warning message

- Posted by the bot as a top-level message.
- Text comes from a configurable ERB template. Default:

  > :wave: This channel has had no activity since *{last_activity_date}*. It will be **archived on {archive_date}**.
  > **To keep it, reply in this thread or add any reaction to this message.** If archiving is fine, no need to do anything.
  > Archived channels can be found in search and unarchived by any member.

- The message carries Slack message metadata:

  ```json
  {"event_type": "slack_tidy_archive_warning",
   "event_payload": {"version": 1, "warned_at": "<iso8601>", "archive_after": "<iso8601>", "rule": "inactive|bot_only", "run_id": "<uuid>"}}
  ```

- **State lives in Slack**, so the tool works the same from any machine. Finding existing warnings:
  1. read recent history with `include_all_metadata=true` and look for messages with `event_type == slack_tidy_archive_warning` from our bot ID;
  2. if metadata cannot be read, fall back to messages from our bot ID whose text contains the hidden marker `‹slack-tidy:warning:v1›` (the template ends with this marker in a context block).
- The local cache stores a copy for speed. Slack remains the source of truth.

### 6.5 `archive apply` logic, per warned channel

1. If `now < archive_after` → skip ("in grace period").
2. **Keep signal** if any of these is true:
   - any reaction on the warning message from a human;
   - any human reply in its thread;
   - any human message in the channel after `warned_at`.
3. Keep signal → post a short thread reply ("Thanks, keeping this channel. Next check after {date}"), record `kept_at` (stored as a metadata reply), and do not archive.
4. No keep signal and the keep signal could be verified → archive.
5. Keep signal could not be verified (missing scopes) → skip and list under "cannot verify".
6. Never archive a channel that was not warned by slack-tidy, even if stale.

### 6.6 `archive plan` report buckets

1. **Ready to archive**: warned, grace period passed, no keep signal.
2. **In grace period**: with countdown.
3. **Will be warned**: auto candidates not yet warned.
4. **Bot-only** (suggested): with bot names and the human/bot message split.
5. **Kept** (in cooldown).
6. **Cannot act**: with the reason (missing scope, unknown activity, cannot post).
7. **Excluded**: with the reason.

---

## 7. Cleanup

### 7.1 Rule engine

`cleanup` runs a list of rule classes in `lib/slack_tidy/cleanup/rules/`. Each rule implements `id`, `description`, `required_capabilities`, `candidates(snapshot) → [Candidate(channel, reason, evidence)]`.

v1 rule: `zero_member_private`. A private channel with 0 members (or 0 members that are not slack-tidy). Config `cleanup.rules.zero_member_private.enabled: true`.

Adding a rule = one class + one config entry. Write a short "how to add a rule" section in `docs/development.md`.

### 7.2 `cleanup apply`

1. Load candidates from the latest `cleanup scan` (auto-scan if stale).
2. Interactive mode: show a `tty-prompt` multi-select (nothing preselected) with name, ID, created date, last activity, reason. Then show the selected list and ask the user to type `delete N channels`.
3. `--from FILE.csv` mode: delete only IDs that are in the file **and** are current candidates. Report any others as "not a candidate, skipped".
4. Before each delete, export everything readable about the channel (info, members, all history readable through the available strategies) to `exports/<channel_id>-<name>-<timestamp>.json`. If the export fails, skip that delete unless `--skip-export` is given.
5. Delete with `admin.conversations.delete`.
6. Append to the audit log (§10.3).

---

## 8. LLM layer

### 8.1 Provider selection

1. `SLACK_TIDY_LLM_PROVIDER=bedrock|anthropic|none` forces a provider.
2. Otherwise, if `BEDROCK_REGION` is set → Bedrock.
3. Otherwise, if `ANTHROPIC_API_KEY` is set or `ANTHROPIC_CREDENTIALS_VIA_PROXY=true` → Anthropic API.
4. Otherwise → none. Print a yellow warning, skip LLM steps, and continue with heuristic-only merge analysis (§9.3).

### 8.2 Interface

`lib/slack_tidy/llm/` contains:

```ruby
module SlackTidy::LLM
  class Client
    # tier: :fast or :smart
    # returns parsed Hash validated against schema, or raises LLM::Error
    def complete_json(tier:, system:, user:, schema:, max_tokens:) end
  end
end
```

Implementations are `AnthropicClient`, `BedrockClient` and `NullClient`. All use the shared HTTP layer.

- **Anthropic**: `POST {ANTHROPIC_BASE_URL or https://api.anthropic.com}/v1/messages`, headers `x-api-key` (unless via proxy), `anthropic-version: 2023-06-01`.
- **Bedrock**: `POST https://bedrock-runtime.{region}.amazonaws.com/model/{modelId}/invoke` (override host with `BEDROCK_ENDPOINT`). The body is the Anthropic Messages format with `anthropic_version: "bedrock-2023-05-31"`, so prompts are identical across providers.
  - `BEDROCK_AUTH=sigv4` (default): sign with `aws-sigv4` using the standard AWS credential chain (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_PROFILE`, container or instance roles).
  - `BEDROCK_AUTH=proxy`: send unsigned. The proxy signs.
- JSON output: tell the model to answer with JSON only, parse it, validate it against a small hand-written schema check, and retry once with the validation error if it fails. On a second failure, mark the item `llm_failed` and continue.

### 8.3 Models

| Tier | Anthropic env (default) | Bedrock env (required when Bedrock is on) |
|---|---|---|
| fast | `ANTHROPIC_MODEL_FAST` (`claude-haiku-5-5`) | `BEDROCK_MODEL_FAST` |
| smart | `ANTHROPIC_MODEL_SMART` (`claude-sonnet-5-5`) | `BEDROCK_MODEL_SMART` |

Bedrock model IDs or inference profile ARNs come from the user. `doctor` fails the LLM check if they are missing.

### 8.4 Cost controls

- `llm.max_channels_per_run` (default 1000).
- `llm.concurrency` (default 4).
- Print an estimated token count before running analysis, and ask for confirmation if it is above `llm.confirm_above_tokens` (default 2,000,000) unless `--yes`.
- Show actual token usage at the end (from API responses).

---

## 9. Merge

### 9.1 `merge scan`

- Same inventory as `archive scan`, plus members per channel.
- Only channels that are **not** archive candidates and not excluded.
- Up to `merge.sample_messages` (default 50) recent **human** messages from the last `merge.sample_days` (default 90), thread replies included.
- Each message is trimmed to `merge.max_chars_per_message` (default 500). The sample per channel is capped at `merge.max_tokens_per_channel` (default 3000, estimated as chars/4).
- User mentions are replaced by `@user`. URLs are shortened to their domain.
- Message samples live in memory only, unless `cache.store_messages: true` (default `false`). Only a hash of the sample (`sample_hash`) and its last message timestamp go into the cache.

### 9.2 `merge plan` pipeline

1. **Profile** (fast tier), once per channel. Cached by `(channel_id, last_message_ts, profile_prompt_version)`, so unchanged channels skip this step.
   - Input: name, topic, purpose, member count, message sample.
   - Output schema:
     ```json
     {"summary": "1-2 sentences", "tags": ["up to 10 lowercase topic tags"],
      "audience": "team|project|cross-functional|social|announcements|external|unknown",
      "name_fits_content": true, "misuse_note": "string or null", "low_evidence": false}
     ```
2. **Candidate pairs** (code only, no LLM). For each pair of channels compute:
   - `member_jaccard` = |A∩B| / |A∪B|
   - `member_containment` = |A∩B| / min(|A|,|B|)
   - `tag_jaccard`
   - `name_similarity`: shared prefix segment (`proj-`, `team-`, ...) plus normalized Levenshtein on the name stem

   Score = weighted sum (weights in config). Keep pairs above `merge.pair_threshold` (default 0.35). To avoid O(n²) cost on very large orgs, first group channels by shared tag or name prefix, and only compare within those groups plus the top-K channels by member overlap per channel.
3. **Clusters**. Union-find over the kept pairs. Split clusters bigger than `merge.max_cluster_size` (default 6) by dropping the weakest edges.
4. **Judge** (smart tier), once per cluster.
   - Input: profiles, stats, pairwise metrics.
   - Output schema:
     ```json
     {"recommendation": "merge|keep_separate|rename",
      "target_channel_id": "C… or null", "proposed_name": "string or null",
      "sources": ["C…"], "reason": "one sentence", "confidence": 0.0}
     ```
5. **Misused channels**: channels with `name_fits_content: false` get their own report section, with the `misuse_note` and a suggested name if the judge offered one.

### 9.3 No LLM

- Skip steps 1 and 4.
- Candidate pairs use members and names only (tag weight is 0).
- The report is labeled **"Heuristic only: no LLM configured"** in a banner.

### 9.4 `merge plan` report

Per cluster, sorted by confidence, then by combined member count:

- Recommendation, proposed name, target channel, one-line reason, confidence badge.
- Table of member channels: name, members, created, last human message, human/bot message counts, summary, tags (shared tags highlighted).
- Member overlap: a two-circle SVG Venn diagram for pairs. For clusters of 3 or more, an overlap matrix (heatmap).
- Activity timeline: weekly message counts over `merge.sample_days`, as aligned SVG sparklines, one per channel.
- Data-source badges (analytics / discovery / history / metadata-only).

---

## 10. Cross-cutting

### 10.1 HTTP layer and proxy

One `SlackTidy::HTTP.connection(base_url, role:)` factory used everywhere.

- Proxy from the standard env vars: `HTTPS_PROXY`, `HTTP_PROXY`, `NO_PROXY` (lowercase versions too). Override per service with `SLACK_PROXY`, `ANTHROPIC_PROXY`, `BEDROCK_PROXY` (`none` disables the proxy for that service).
- Custom CA bundle for TLS-intercepting proxies: `SSL_CERT_FILE` or `SLACK_TIDY_CA_BUNDLE`.
- Timeouts: connect 10s, read 60s (LLM 180s). Configurable.
- Retries as in §5.4.
- User-Agent: `slack-tidy/<version>`.
- Logging: method, host, path, status and latency at debug level. **Never log** `Authorization`, `x-api-key`, AWS signature headers, tokens in query strings, or request/response bodies (unless `SLACK_TIDY_DEBUG_BODIES=true`, which `doctor` warns about).
- `doctor` prints the effective proxy per service (with credentials masked) and makes one request per service through it.

The proxy is optional everywhere.

### 10.2 Configuration

Precedence: CLI flag > env var > config file > default.

Ship `slack-tidy.example.yml` with every option commented. Every config key can be overridden by an env var using the pattern `SLACK_TIDY_<SECTION>_<KEY>` (for example `SLACK_TIDY_ARCHIVE_GRACE_DAYS=14`). `doctor` validates the config and prints the effective values (secrets masked).

### 10.3 Local data

Data directory: `SLACK_TIDY_DATA_DIR` (default `./.slack-tidy/` locally, `/data` in the container). It contains:

- `cache.sqlite3`: channels, members, activity, analytics day files, warnings, LLM profiles, run metadata. Every row carries `scanned_at` and `source`.
- `audit.jsonl`: one line per **write** action (`warn`, `keep_ack`, `archive`, `delete`, `invite_bot`, `post_summary`) with timestamp, run_id, channel ID/name, action, result, and dry-run flag.
- `reports/` and `exports/` (both paths configurable).

`.gitignore` covers the data dir, reports, exports and `.env`.

### 10.4 Safety rules (enforced in code, with tests)

1. No write without the plan/confirm flow (or `--yes`). `--dry-run` blocks every write at the HTTP layer: any non-read Slack method raises an error in dry-run mode.
2. `--limit` / `max_actions_per_run` caps writes per run.
3. Excluded channels are never written to.
4. `archive apply` only archives channels slack-tidy warned, after the grace period, with a verified absence of keep signals.
5. `cleanup apply` never preselects. It always requires the typed confirmation (or `--from`), and exports before deleting.
6. All writes are idempotent. Re-running never double-warns, double-archives or errors on already-archived channels.

### 10.5 Summary post (`--post-summary`)

A short Block Kit message:

- command, dry-run flag
- counts per bucket
- top 10 channel names per action
- degraded capabilities
- the report path is not linked (it's local), only mentioned

---

## 11. Repository layout

```
.
├── .devcontainer/
│   ├── devcontainer.json
│   └── Dockerfile
├── .github/
│   ├── copilot-instructions.md
│   └── workflows/ci.yml
├── bin/
│   ├── setup
│   └── slack-tidy
├── exe/slack-tidy
├── lib/slack_tidy/
│   ├── cli.rb, cli/{archive,merge,cleanup,cache,doctor}.rb
│   ├── config.rb, capabilities.rb, http.rb, logger.rb, audit_log.rb, cache.rb
│   ├── slack/{client,admin,analytics,discovery,history,messages,classifier}.rb
│   ├── archive/{scanner,planner,warner,applier}.rb
│   ├── merge/{scanner,profiler,pairing,clustering,judge,planner}.rb
│   ├── cleanup/{scanner,planner,applier,exporter}.rb, cleanup/rules/zero_member_private.rb
│   ├── llm/{client,anthropic_client,bedrock_client,null_client,schema}.rb
│   ├── report/{html_renderer,table_renderer,json_renderer}.rb
│   └── report/templates/{layout,archive,merge,cleanup}.html.erb
├── spec/ (mirrors lib/, plus spec/fixtures/slack/*.json)
├── docs/
│   ├── slack-app-setup.md
│   ├── permissions.md
│   ├── configuration.md
│   ├── commands.md
│   ├── proxy.md
│   ├── llm.md
│   ├── deployment.md
│   ├── development.md
│   └── architecture.md
├── Dockerfile
├── slack-app-manifest.yml
├── slack-tidy.example.yml
├── .env.example
├── Gemfile, Gemfile.lock, .rubocop.yml, .gitignore, .dockerignore
├── LICENSE (MIT)
└── README.md
```

---

## 12. HTML report requirements

- **One self-contained file.** Inline CSS and JS, inline SVG. **No external requests** (no CDNs, no fonts), because it is opened on corporate machines and may contain internal channel names.
- Light and dark mode (`prefers-color-scheme`).
- Header:
  - workspace/org name
  - generated time
  - command and config summary
  - capability badges
  - dry-run banner if applicable
  - LLM provider and models
- Tabs or sections per bucket (archive, cleanup) or per cluster (merge).
- Sortable and filterable tables in vanilla JS. Columns include channel name, ID, visibility, members, created, last human message, last bot message, data source, reason.
- Slack deep links `https://app.slack.com/client/<team_id>/<channel_id>` per channel.
- "Copy IDs" button per table (produces CSV usable with `cleanup apply --from`).
- Works offline. Readable when printed.

---

## 13. Dev container (Phase 0)

`.devcontainer/devcontainer.json`:

- Build from `.devcontainer/Dockerfile` (base `mcr.microsoft.com/devcontainers/ruby:3.4`, plus `sqlite3`, `libsqlite3-dev`, `build-essential`, `git`, `curl`, `ca-certificates`).
- `remoteEnv` passes through from `localEnv`:
  - `HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY` and their lowercase forms
  - `SSL_CERT_FILE`
  - all `SLACK_*`, `ANTHROPIC_*`, `BEDROCK_*` and `AWS_*` vars used by the tool

  Use `${localEnv:VAR}` with empty defaults.
- `build.args` pass the proxy vars, so `apt`, `gem` and `bundle` work behind a proxy during the image build.
- Optional corporate CA: if `.devcontainer/certs/*.crt` exists, copy it into `/usr/local/share/ca-certificates/` and run `update-ca-certificates`. Gitignore the `certs` folder contents and keep a `.gitkeep`.
- Optional AWS config: mount `~/.aws` read-only with a `"consistency": "cached"` bind mount. Document that the mount may need to be removed on hosts without `~/.aws`.
- `postCreateCommand`: `bin/setup` (bundle install, create the data dir, copy `slack-tidy.example.yml` → `slack-tidy.yml` and `.env.example` → `.env` if missing).
- VS Code extensions: `Shopify.ruby-lsp`, `GitHub.copilot`, `GitHub.copilot-chat`, `redhat.vscode-yaml`.
- Load `.env` into the container environment through `runArgs: ["--env-file", ".env"]`. Create an empty `.env` in `initializeCommand` if it is missing, so the container still starts.

**After creating the dev container files, STOP.** Tell the user:

> The dev container is ready. In VS Code run **"Dev Containers: Reopen in Container"**, wait for setup to finish, then reopen this chat and say **"continue"**. I'll pick up at Phase 1.

Do not create any other files in Phase 0.

---

## 14. Production container

Root `Dockerfile`:

- Multi-stage build with a `ruby:3.4-slim` runtime.
- Installs gems without dev/test groups.
- Runs as a non-root user with UID 10001.
- `WORKDIR /app`, `ENV SLACK_TIDY_DATA_DIR=/data`, `VOLUME /data`, `ENTRYPOINT ["slack-tidy"]`, `CMD ["doctor"]`.
- Works with a read-only root filesystem (writes only to `/data` and `/tmp`).
- Honors proxy and CA env vars at runtime. Takes a `CA_BUNDLE` build arg to bake in a corporate CA.
- Includes `HEALTHCHECK NONE` (it's a batch job).

`docs/deployment.md` covers:

- `docker run` examples (env file, `/data` volume, proxy, CA mount)
- a Kubernetes `CronJob` example (monthly `archive warn`, then `archive apply` 8 days later, with a PVC for `/data`), with secrets from env vars or no secrets when the proxy injects credentials
- an ECS scheduled task outline
- recommended cadence:
  - `archive warn` weekly or monthly
  - `archive apply` after the grace period
  - `merge plan` monthly, reviewed by a human
  - `cleanup plan` monthly
- that state lives in Slack, so local cache loss is safe

---

## 15. Documentation

### README.md

Keep it under ~80 lines, in typical GitHub style:

1. One-line description, plus a 3-bullet feature list.
2. Quick start (dev container → `slack-tidy doctor` → `slack-tidy archive plan --dry-run`).
3. Command overview (the tree from §4).
4. Links to each `docs/` file.
5. Safety summary (3 bullets).
6. License.

No long explanations.

### docs/

| File | Content |
|---|---|
| `slack-app-setup.md` | Create the app from the manifest, org vs workspace install, token types, requesting the Discovery API, verifying with `doctor` |
| `permissions.md` | Full capability matrix: feature → scopes/tokens → fallback → what you lose. Example `doctor` output for minimal, typical and full setups. |
| `configuration.md` | Every config key, default, env var override, examples |
| `commands.md` | Every command and flag, with examples and sample output |
| `proxy.md` | Proxy env vars, per-service overrides, CA bundles, the credential-injection contract (`X-Slack-Tidy-Token-Role`, `BEDROCK_AUTH=proxy`, `ANTHROPIC_CREDENTIALS_VIA_PROXY`), troubleshooting |
| `llm.md` | Provider selection order, model env vars, Bedrock setup (model access, inference profiles, IAM `bedrock:InvokeModel`), what data is sent to the LLM, cost controls, profile caching |
| `deployment.md` | §14 |
| `development.md` | Dev container, running tests and lint, fixtures, adding a cleanup rule, adding a data-source strategy, release checklist |
| `architecture.md` | Module map, data flow per group, the capability/strategy pattern, state-in-Slack design, the cache schema |

### .github/copilot-instructions.md

Short conventions for future AI sessions:

- Ruby style
- no Rails
- shared HTTP layer only
- every Slack write goes through the safety gate
- every data need goes through strategies with capability checks
- tests required for new rules and strategies
- point to `spec.md` and `docs/architecture.md`

---

## 16. Testing

- Unit tests for:
  - message classification (§6.2)
  - stale rules and buckets
  - keep-signal detection
  - exclusions
  - pairing metrics and clustering
  - schema validation
  - config precedence
  - proxy selection (including `NO_PROXY`)
  - header redaction
- Capability degradation tests: run each `plan` against fixtures with
  1. bot token only, non-Enterprise;
  2. bot + admin, no analytics, no Discovery;
  3. everything.

  Assert the correct warnings, buckets and exit code 2 vs 0.
- Safety tests:
  - dry-run blocks all write methods at the HTTP layer
  - `--limit` is honored
  - excluded channels are never written
  - `archive apply` never archives unwarned channels
  - `cleanup apply` never deletes non-candidates from `--from`
- LLM tests use a fake client that returns canned JSON, including one invalid response to exercise the retry.
- HTTP is fully stubbed with WebMock. No real network in tests.
- CI (`.github/workflows/ci.yml`): rubocop + rspec on push and PR.

---

## 17. Build phases

Work through the phases in order. At the end of each phase:

- run `bundle exec rspec` and `bundle exec rubocop` and fix any failures
- update the docs touched by that phase
- give a 3–5 line summary

Commit after each phase with a clear message if git is initialized.

| Phase | Deliverable | Done when |
|---|---|---|
| **0** | `.devcontainer/*`, `.gitignore`, `.env.example` (all vars, empty, commented), `bin/setup` | Files exist. **Stop and ask the user to reopen in the container (§13).** |
| **1** | Gemfile, CLI skeleton (all commands, stubs print "not implemented"), config loading + precedence, logger, HTTP layer with proxy/CA/retry/redaction, audit log, cache schema, `version` | `slack-tidy help` lists all commands; config and HTTP specs pass |
| **2** | Slack client (tokens, proxy-injected credentials, pagination, rate limits), capability probing, `doctor` with the capability matrix | `doctor` runs against fixtures for all three permission levels with the correct output and exit codes |
| **3** | Data-source strategies (§5.4), message classifier, analytics fetch + cache, Discovery adapter, `archive scan`, `archive plan` (table + JSON) | Buckets correct across permission fixtures |
| **4** | `archive warn` (template, metadata, marker, bot invite option), `archive apply` (keep signals, ack, archive), safety gate, `--post-summary` | All archive safety tests pass |
| **5** | `cleanup scan/plan/apply` with the rule engine, exporter, interactive selection, `--from` | Cleanup safety tests pass |
| **6** | LLM layer (Anthropic, Bedrock with SigV4 and proxy auth, Null), schema validation, cost controls | LLM specs pass with fakes; `doctor` shows the provider and models |
| **7** | `merge scan/plan`: sampling, profiles with caching, pairing, clustering, judge, heuristic-only mode, v2 stubs | Merge specs pass with and without the LLM |
| **8** | HTML report renderer for all three groups (§12), `--format`, `--open` | Reports render from fixtures with no external requests (assert there is no `http` in `src`/`href` except Slack deep links) |
| **9** | Production `Dockerfile`, `.dockerignore`, `slack-app-manifest.yml`, `slack-tidy.example.yml`, `cache info/clear`, CI workflow | `docker build` succeeds; the container runs `doctor` |
| **10** | Final docs: README + all `docs/` files + `copilot-instructions.md`. Review the whole codebase against this spec and list any gaps. | Every section of this spec is implemented or explicitly listed as a known gap |

### General rules for the builder

- Prefer small, plain Ruby objects. No metaprogramming tricks.
- Do not add dependencies beyond §3 without a clear need. If you add one, say why in the phase summary.
- Never hardcode a company name, workspace, channel or token anywhere.
- When an API detail in this spec seems wrong (method name, field, scope), check against Slack, Anthropic or AWS docs if you have web access. Otherwise implement it behind a constant marked `TODO(verify)` and list it in the phase summary.
- If the user's environment lacks something (Docker in Docker, network), skip that verification step, say so, and continue.
