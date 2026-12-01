# Permissions and capabilities

slack-tidy probes what it can do once per run and degrades instead of failing. Each data need has an ordered list of strategies. The first available one wins, and reports show which source each value came from.

## Capability matrix

| Need | Strategy 1 | Strategy 2 | Strategy 3 | If none works |
|---|---|---|---|---|
| List all channels | `admin.conversations.search` (admin token) | `conversations.list` (bot) | | Run stops: no way to list |
| Members | `conversations.members` (bot; private needs membership) | Discovery | member count only | Overlap uses counts, or is "unknown" |
| Activity, public | Analytics daily files (`admin.analytics.getFile`) | Discovery history | `conversations.history` (bot must be a member) | Activity "unknown": never warned |
| Activity, private | Discovery history | `conversations.history` (bot must be a member) | | Same |
| Human vs bot | Message classification | Analytics: posted minus posted by members | | Treated as "any activity" |
| Message samples (merge) | Discovery history | `conversations.history` | | Profile from name, topic and purpose, flagged `low_evidence` |
| Post a warning | `chat.postMessage` (bot) | Invite the bot first (`admin.conversations.invite`) if `archive.invite_bot_to_private` | | Listed as "cannot warn" |
| Read keep signals | `conversations.replies` + `reactions.get` | Discovery history | | Not archived; listed as "cannot verify" |
| Archive | `admin.conversations.archive` (admin) | `conversations.archive` (bot, member) | | Listed as "cannot archive" |
| Delete | `admin.conversations.delete` (admin) | | | `cleanup apply` refuses |
| Post a summary | `chat.postMessage` (bot) | | | Warning, run continues |

Notes:

- **Analytics** covers public channels only, one file per day. slack-tidy aggregates the last `analytics.lookback_days` files (default 30) and caches each day. Bot-only detection from analytics needs a lookback of at least `archive.human_inactive_days`. With a shorter window, a channel that shows bot posts but no human posts is checked through message history when that is available, and is otherwise never called bot-only.
- **Discovery** can return deleted or edited message versions. Deleted ones are ignored.
- **Rate limits**: HTTP 429 is retried after `Retry-After`. 5xx and network errors are retried with exponential backoff and jitter, up to `http.max_attempts` (default 5). Pagination always follows the cursor.

## Exit codes

`0` full capabilities, `2` degraded (a capability the command cares about is missing, or data is partial), `3` configuration error (including no credentials), `1` other errors, `4` aborted by the user.

| Command | Capabilities that count |
|---|---|
| `archive *` | bot, admin, analytics, discovery |
| `cleanup *` | admin |
| `merge plan` | bot, admin, discovery, LLM |

## Example `doctor` output

### Minimal: bot token only (exit 2)

```
Proxy: slack=none, anthropic=none, bedrock=none
✓ Bot token
⚠ Admin token: no admin token — fix: Set SLACK_ADMIN_TOKEN (docs/slack-app-setup.md)
⚠ Analytics API: needs the admin token — fix: Set SLACK_ADMIN_TOKEN with admin.analytics:read
⚠ Discovery API: no discovery token — fix: Set SLACK_DISCOVERY_TOKEN (Enterprise only; ask Slack to enable the Discovery API)
⚠ LLM: no LLM configured — fix: Set BEDROCK_REGION or ANTHROPIC_API_KEY (docs/llm.md)
⚠ Enterprise org: not an Enterprise org (or no token to tell)

     Feature               Source                                  Notes
 ⚠   List all channels     conversations.list                      private channels limited to those where the bot is a member; fix: Add an admin token with admin.conversations:read
 ⚠   Activity (public)     conversations.history                   bot must be a member of each channel; fix: Enable analytics or Discovery
 ⚠   Activity (private)    conversations.history                   only private channels the bot is in; fix: Enable Discovery
 ✓   Post warnings         chat.postMessage
 ✓   Verify keep signals   conversations.replies + reactions.get
 ⚠   Archive               conversations.archive                   bot must be a member of the channel; fix: Add the admin token
 ✗   Delete                -                                       cleanup apply refuses; fix: Set SLACK_ADMIN_TOKEN with admin.conversations:write

Degraded: some features are limited (exit 2).
```

### Typical: bot + admin token, no Enterprise features (exit 2)

```
✓ Bot token
✓ Admin token
⚠ Analytics API: admin.analytics.getFile: not_an_enterprise — fix: Enterprise Grid plus the admin.analytics:read user scope are required.
⚠ Discovery API: no discovery token — fix: Set SLACK_DISCOVERY_TOKEN (Enterprise only; ask Slack to enable the Discovery API)
⚠ LLM: no LLM configured — fix: Set BEDROCK_REGION or ANTHROPIC_API_KEY (docs/llm.md)

     Feature               Source                                  Notes
 ✓   List all channels     admin.conversations.search
 ⚠   Activity (public)     conversations.history                   bot must be a member of each channel; fix: Enable analytics or Discovery
 ⚠   Activity (private)    conversations.history                   only private channels the bot is in; fix: Enable Discovery
 ✓   Post warnings         chat.postMessage
 ✓   Verify keep signals   conversations.replies + reactions.get
 ✓   Archive               admin.conversations.archive
 ✓   Delete                admin.conversations.delete
```

### Full: everything available (exit 0)

```
LLM: bedrock (fast=us.anthropic.claude-haiku, smart=us.anthropic.claude-sonnet)
✓ Bot token
✓ Admin token
✓ Analytics API
✓ Discovery API
✓ LLM
✓ Enterprise org

     Feature               Source                                  Notes
 ✓   List all channels     admin.conversations.search
 ✓   Activity (public)     admin.analytics.getFile
 ✓   Activity (private)    discovery history
 ✓   Post warnings         chat.postMessage
 ✓   Verify keep signals   conversations.replies + reactions.get
 ✓   Archive               admin.conversations.archive
 ✓   Delete                admin.conversations.delete

All capabilities available.
```

## Details that are marked `TODO(verify)`

Slack and Discovery documentation was not available while building, so these are isolated and flagged in the code:

- Discovery method names and parameters: `lib/slack_tidy/slack/discovery.rb`.
- Analytics `date_last_active` semantics: `lib/slack_tidy/slack/analytics.rb`.
- `admin.conversations.search` parameters: `lib/slack_tidy/slack/inventory.rb`.
- `admin.conversations.invite` and `admin.conversations.delete` parameters: `lib/slack_tidy/archive/warner.rb`, `lib/slack_tidy/cleanup/applier.rb`.
