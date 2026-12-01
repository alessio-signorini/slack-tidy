# Development

## Dev container

Open the folder in VS Code and run **Dev Containers: Reopen in Container**. The image is built from `.devcontainer/Dockerfile` (Ruby 3.4, SQLite, build tools). `postCreateCommand` runs `bin/setup`: `bundle install`, creates the data dir, copies `slack-tidy.example.yml` to `slack-tidy.yml` and `.env.example` to `.env` if they are missing.

- Proxy variables are passed to the build (`build.args`) and at runtime (`remoteEnv`), so `apt`, `gem` and `bundle` work behind a proxy.
- Drop corporate CA certificates (`*.crt`) into `.devcontainer/certs/` before building. The folder content is git-ignored.
- `~/.aws` is bind-mounted read-only for Bedrock. Remove the mount in `devcontainer.json` on hosts that do not have `~/.aws`, otherwise the container will not start.
- `.env` is loaded into the container environment through `runArgs`. `initializeCommand` creates an empty one if it is missing.

## Tests and lint

```sh
bundle exec rspec
bundle exec rubocop        # add -A to auto-correct
```

- HTTP is fully stubbed with WebMock. There is no real network in tests.
- `spec/support/fake_slack.rb` is a fake Slack workspace built from `spec/fixtures/slack/workspace.json`. It has three profiles: `:bot_only` (bot token, not Enterprise), `:bot_admin` (no analytics, no Discovery) and `:full`. Add a channel to the fixture JSON and the fake serves it through every method it implements (history, replies, reactions, members, analytics files, Discovery).
- `spec/support/fake_llm.rb` returns canned LLM replies and still runs the real retry and validation.
- `spec/support/helpers.rb` has `build_context`, which makes a `Context` with a temp data dir.
- The suite covers message classification, stale rules and buckets, keep signals, exclusions, config precedence, proxy selection (including `NO_PROXY`), header redaction, schema validation, pairing and clustering, the three capability profiles for each plan, and the safety rules.

Safety tests that must keep passing: dry-run blocks all Slack write methods at the HTTP layer; `--limit` is honored; excluded channels are never written to; `archive apply` never archives unwarned channels; `cleanup apply` never deletes non-candidates from `--from`.

## Fixtures

Channel fields in `workspace.json`: `id`, `name`, `private`, `general`, `shared`, `created_days_ago`, `members`, `bot_member` (default true), `human_days_ago` / `human_count`, `bot_days_ago` / `bot_count` / `bot_name`, `join_days_ago` (a `channel_join` event), and `warning: {days_ago, reactions, replies}` for an existing slack-tidy warning. Timestamps are relative to the `now` the test passes, so the data never goes stale.

## Adding a cleanup rule

A rule is one class plus one config entry.

1. Create `lib/slack_tidy/cleanup/rules/<rule_id>.rb`:

   ```ruby
   module SlackTidy
     module Cleanup
       module Rules
         class DormantEmpty
           def id = "dormant_empty"
           def description = "Channels with no messages ever"
           def required_capabilities = [] # capability names, e.g. [:admin]

           # snapshot.channels: [Channel]; snapshot.activities: {channel_id => Activity}
           def candidates(snapshot)
             snapshot.channels.filter_map do |channel|
               activity = snapshot.activities[channel.id]
               next unless activity && activity.last_message_ts.nil?

               Candidate.new(channel: channel, rule_id: id, reason: "no messages ever", evidence: {})
             end
           end
         end
       end
     end
   end
   ```

2. Require it in `lib/slack_tidy.rb` and add it to `Cleanup::Rules.all` in `lib/slack_tidy/cleanup/rules.rb`.
3. Add its default to `Config::DEFAULTS` (`cleanup.rules.<id>.enabled`) and a commented entry to `slack-tidy.example.yml`.
4. Add a spec. Rules run over the cached snapshot, so they need no Slack calls. If a rule needs a capability the run lacks, it is skipped and the plan is marked degraded.

The planner, report, table, HTML and `apply` pick the rule up automatically (one bucket per rule). `apply` still only deletes current candidates.

## Adding a data-source strategy

Every data need is an ordered list of strategies behind a capability check.

1. Add the capability probe to `Capabilities` if the strategy needs a new token, scope or API. Probes return `available`, `missing` (with reason and fix) or `error`, and never raise.
2. Add the strategy where the need is resolved: `Slack::Inventory` (channels), `Slack::History` (messages), `Slack::Analytics` (public activity), `Archive::Scanner#resolve_activity`, `Merge::MemberReader` (members), `Archive::KeepSignal`.
3. Try it in order. Treat `Slack::ApiError#unavailable?` (missing scope, not in channel, and so on) as "next strategy", and let other errors surface.
4. Record the `source` on the data you produce so reports show where it came from.
5. Update `Capabilities#features` and [permissions.md](permissions.md), and add a spec for each of the permission profiles it affects.
6. If an API detail is a guess, put it behind a constant and mark it `TODO(verify)`.

## Writing to Slack

All writes go through `SafetyGate#write` (dry-run, `--limit`, exclusions, audit log). Never call `client.call` for a write method outside it. Unknown Slack methods are treated as writes by `HTTP.write_method?`. Add new read-only methods to `HTTP::SLACK_READ_METHODS`, otherwise dry-run will block them.

## Release checklist

1. `bundle exec rspec` and `bundle exec rubocop` are clean.
2. Bump `lib/slack_tidy/version.rb` and `Cache::SCHEMA_VERSION` if the schema changed (an older cache is rebuilt).
3. Resolve or re-confirm each `TODO(verify)` (`grep -rn "TODO(verify)" lib`).
4. `docker build -t slack-tidy .` and `docker run --rm slack-tidy` (runs `doctor`; with no credentials it should exit 3 with a hint).
5. Update the docs touched by the change. Tag the release. slack-tidy is not published to RubyGems.
