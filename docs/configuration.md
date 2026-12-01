# Configuration

Precedence: **CLI flag > env var > config file > default.**

The config file is the first of: `--config PATH`, `$SLACK_TIDY_CONFIG`, `./slack-tidy.yml`. With none of those, defaults apply. [slack-tidy.example.yml](../slack-tidy.example.yml) lists every option, commented, with its default. `bin/setup` copies it to `slack-tidy.yml` if that is missing. A section whose options are all commented out is fine.

Every key can be overridden with `SLACK_TIDY_<SECTION>_<KEY>`, for example `SLACK_TIDY_ARCHIVE_GRACE_DAYS=14`. Booleans accept `true/false/1/0/yes/no/on/off`, lists are comma-separated. Invalid values stop the run with exit code 3 and a hint. `slack-tidy doctor` prints the effective values (secret-looking keys are masked).

Environment variables that are not config keys (tokens, proxies, LLM) are in [.env.example](../.env.example), [proxy.md](proxy.md) and [llm.md](llm.md).

## Keys

| Key | Default | Env override |
|---|---|---|
| `data_dir` | `.slack-tidy` (`/data` in the container) | `SLACK_TIDY_DATA_DIR` |
| `reports_dir` | `./reports` (`/data/reports` in the container) | `SLACK_TIDY_REPORTS_DIR` |
| `exports_dir` | `./exports` (`/data/exports` in the container) | `SLACK_TIDY_EXPORTS_DIR` |
| `max_age` | `24h` | `SLACK_TIDY_MAX_AGE` |
| `limit` | unset (falls back to `archive.max_actions_per_run`) | `SLACK_TIDY_LIMIT` |
| `archive.inactive_days` | `90` | `SLACK_TIDY_ARCHIVE_INACTIVE_DAYS` |
| `archive.human_inactive_days` | `90` | `SLACK_TIDY_ARCHIVE_HUMAN_INACTIVE_DAYS` |
| `archive.grace_days` | `7` | `SLACK_TIDY_ARCHIVE_GRACE_DAYS` |
| `archive.keep_cooldown_days` | `90` | `SLACK_TIDY_ARCHIVE_KEEP_COOLDOWN_DAYS` |
| `archive.min_channel_age_days` | `30` | `SLACK_TIDY_ARCHIVE_MIN_CHANNEL_AGE_DAYS` |
| `archive.invite_bot_to_private` | `false` | `SLACK_TIDY_ARCHIVE_INVITE_BOT_TO_PRIVATE` |
| `archive.warn_bot_only` | `false` | `SLACK_TIDY_ARCHIVE_WARN_BOT_ONLY` |
| `archive.max_actions_per_run` | `50` | `SLACK_TIDY_ARCHIVE_MAX_ACTIONS_PER_RUN` |
| `archive.warning_template` | built-in | `SLACK_TIDY_ARCHIVE_WARNING_TEMPLATE` |
| `exclusions.general_channel` | `true` | `SLACK_TIDY_EXCLUSIONS_GENERAL_CHANNEL` |
| `exclusions.shared_externally` | `true` | `SLACK_TIDY_EXCLUSIONS_SHARED_EXTERNALLY` |
| `exclusions.names` | `["announce-*", "it-*", "legal-*", "hr-*"]` | `SLACK_TIDY_EXCLUSIONS_NAMES` |
| `exclusions.ids` | `[]` | `SLACK_TIDY_EXCLUSIONS_IDS` |
| `exclusions.min_members` | unset | `SLACK_TIDY_EXCLUSIONS_MIN_MEMBERS` |
| `cleanup.rules.zero_member_private.enabled` | `true` | `SLACK_TIDY_CLEANUP_RULES_ZERO_MEMBER_PRIVATE_ENABLED` |
| `analytics.lookback_days` | `30` | `SLACK_TIDY_ANALYTICS_LOOKBACK_DAYS` |
| `cache.store_messages` | `false` | `SLACK_TIDY_CACHE_STORE_MESSAGES` |
| `http.connect_timeout` / `read_timeout` / `llm_read_timeout` | `10` / `60` / `180` seconds | `SLACK_TIDY_HTTP_CONNECT_TIMEOUT`, ... |
| `http.max_attempts` | `5` | `SLACK_TIDY_HTTP_MAX_ATTEMPTS` |
| `http.tier2_concurrency` / `tier3_concurrency` | `1` / `3` (reserved: scans are sequential in v1) | `SLACK_TIDY_HTTP_TIER2_CONCURRENCY`, ... |
| `llm.provider` | auto | `SLACK_TIDY_LLM_PROVIDER` |
| `llm.max_channels_per_run` | `1000` | `SLACK_TIDY_LLM_MAX_CHANNELS_PER_RUN` |
| `llm.concurrency` | `4` | `SLACK_TIDY_LLM_CONCURRENCY` |
| `llm.confirm_above_tokens` | `2000000` | `SLACK_TIDY_LLM_CONFIRM_ABOVE_TOKENS` |
| `merge.sample_messages` | `50` | `SLACK_TIDY_MERGE_SAMPLE_MESSAGES` |
| `merge.sample_days` | `90` | `SLACK_TIDY_MERGE_SAMPLE_DAYS` |
| `merge.max_chars_per_message` | `500` | `SLACK_TIDY_MERGE_MAX_CHARS_PER_MESSAGE` |
| `merge.max_tokens_per_channel` | `3000` (chars / 4) | `SLACK_TIDY_MERGE_MAX_TOKENS_PER_CHANNEL` |
| `merge.pair_threshold` | `0.35` | `SLACK_TIDY_MERGE_PAIR_THRESHOLD` |
| `merge.max_cluster_size` | `6` | `SLACK_TIDY_MERGE_MAX_CLUSTER_SIZE` |
| `merge.top_k_overlap` | `10` | `SLACK_TIDY_MERGE_TOP_K_OVERLAP` |
| `merge.weights.member_jaccard` / `member_containment` / `tag_jaccard` / `name_similarity` | `0.35` / `0.25` / `0.25` / `0.15` | `SLACK_TIDY_MERGE_WEIGHTS_<NAME>` |

`max_age` and `--max-age` take durations such as `30m`, `24h` or `7d`.

## Archive rules

| Setting | Meaning |
|---|---|
| `archive.inactive_days` | No messages of any kind (human or bot) for this long: the channel is an **auto** candidate and gets warned. |
| `archive.human_inactive_days` | No human messages for this long but recent bot activity: the **bot-only** bucket. Suggested, and warned only with `archive.warn_bot_only: true` or `--include-bot-only`. |
| `archive.grace_days` | Days between the warning and the archive. |
| `archive.keep_cooldown_days` | After a keep signal, do not warn again for this long. |
| `archive.min_channel_age_days` | Never warn channels younger than this. |
| `archive.invite_bot_to_private` | Let slack-tidy add the bot to private channels (admin token) so it can warn them. |
| `archive.max_actions_per_run` | Cap on warnings or archives per run. `--limit` overrides it. |

Ignored as activity: join, leave, topic, purpose, rename, archive, unarchive and pin messages, and everything slack-tidy posted. Thread replies count.

## Exclusions

Apply to all three groups. Excluded channels appear in reports with the reason and are never written to.

```yaml
exclusions:
  general_channel: true
  shared_externally: true
  names: ["announce-*", "it-*", "legal-*", "hr-*"]
  ids: []
  min_members: null   # e.g. 500 -> never touch channels this large
```

## Customizing the warning

Point `archive.warning_template` at an ERB file. Available variables: `last_activity_date`, `archive_date`, `channel_name`, `grace_days`. Use Slack mrkdwn (`*bold*`). Slack message metadata and a hidden marker are added by slack-tidy, so changing the text never breaks warning detection.

## Examples

```sh
SLACK_TIDY_ARCHIVE_GRACE_DAYS=14 slack-tidy archive warn --dry-run
slack-tidy archive plan --config ./team-a.yml --max-age 6h
```
