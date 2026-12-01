# Slack app setup

slack-tidy talks to Slack with up to three tokens. **Every token and every scope is optional.** The tool detects what it has, tells you what is missing, and does as much as it can. See [permissions.md](permissions.md) for the full matrix.

## 1. Create the app from the manifest

1. Go to <https://api.slack.com/apps> and choose **Create New App > From a manifest**.
2. Pick the workspace (or, on Enterprise Grid, your organization's workspace) and paste [slack-app-manifest.yml](../slack-app-manifest.yml).
3. Review and create. The manifest has no event subscriptions, no interactivity and no Socket Mode, so Slack never calls you.

## 2. Install the app

- **Enterprise Grid**: install at the **organization level** (the manifest enables org-wide deployment). An org admin or owner must approve it.
- **Single workspace**: install to the workspace. The `admin.*` user scopes only work on Enterprise Grid.

## 3. Which token is which

| Env var | Token | Where to find it | Used for |
|---|---|---|---|
| `SLACK_BOT_TOKEN` | Bot token (`xoxb-`) | OAuth & Permissions > Bot User OAuth Token | Posting warnings, reading channels the bot is in, fallbacks |
| `SLACK_ADMIN_TOKEN` | User token (`xoxp-`) of an org or workspace admin or owner | OAuth & Permissions > User OAuth Token, from the same install | `admin.*` methods: org-wide listing, archive, delete, invite, analytics |
| `SLACK_DISCOVERY_TOKEN` | Discovery API token | Provided by Slack when enabled | Reading message history in any channel, including private ones |

Put them in `.env` (the dev container loads it) or in the environment. If a proxy injects credentials instead, see [proxy.md](proxy.md).

## 4. Requesting the Discovery API

The Discovery API is Enterprise-only and must be enabled by Slack for your org. Ask your Slack account team or Slack support. They give you the documentation and the token. The method names slack-tidy calls are in one place, [lib/slack_tidy/slack/discovery.rb](../lib/slack_tidy/slack/discovery.rb), marked `TODO(verify)`. Check them against your documentation before you rely on Discovery.

## 5. Scopes and what they enable

| Scope | Token | Feature | Without it |
|---|---|---|---|
| `channels:read`, `groups:read` | bot | List channels the bot can see | Cannot list without an admin token |
| `channels:history`, `groups:history` | bot | Read activity and message samples | Activity "unknown" unless analytics or Discovery is available |
| `chat:write` | bot | Post warnings, acknowledgements and summaries | `archive warn` cannot warn anything |
| `chat:write.public` | bot | Warn public channels the bot has not joined | Only channels the bot is a member of can be warned |
| `reactions:read` | bot | Verify keep signals | Needs Discovery, or `archive apply` refuses to archive |
| `channels:manage`, `groups:write` | bot | Archive where the bot is a member | Needs the admin token to archive |
| `admin.conversations:read` | admin | Org-wide channel listing | Falls back to the bot's view (private channels limited) |
| `admin.conversations:write` | admin | Archive, delete, invite the bot | Deleting is impossible; archiving falls back to the bot |
| `admin.analytics:read` | admin | Last activity for public channels | Falls back to Discovery or message history |

## 6. Verify

```sh
bin/slack-tidy doctor
```

It prints which tokens work, the scopes it found, and a feature matrix with the setting that would fix each gap.
