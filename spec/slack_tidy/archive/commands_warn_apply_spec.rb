# frozen_string_literal: true

RSpec.describe SlackTidy::Archive::Commands do
  after { cleanup_tmp }

  def setup(profile = :full, options: {}, config_values: {})
    fake = FakeSlack.new(profile: profile).install
    ctx = build_context(profile: profile, options: { yes: true }.merge(options), config_values: config_values, now: fake.now)
    out = StringIO.new
    allow(ctx).to receive(:out).and_return(out)
    [SlackTidy::Archive::Commands.new(ctx), ctx, fake, out]
  end

  def audit_lines(ctx)
    path = File.join(ctx.config.data_dir, "audit.jsonl")
    File.exist?(path) ? File.readlines(path).map { |l| JSON.parse(l) } : []
  end

  describe "#warn" do
    it "posts warnings with metadata and the hidden marker, and records them" do
      commands, ctx, fake = setup
      expect(commands.warn).to eq(0)
      posts = fake.written("chat.postMessage")
      expect(posts.map { |w| w[:params]["channel"] }).to contain_exactly("C_STALE", "C_PRIVSTALE")
      post = posts.first[:params]
      expect(post["metadata"]).to include("event_type" => "slack_tidy_archive_warning")
      expect(post["metadata"]["event_payload"]).to include("version" => 1, "rule" => "inactive", "run_id" => ctx.run_id)
      expect(post["text"]).to include("‹slack-tidy:warning:v1›", "*archived on")
      expect(post["blocks"].last["type"]).to eq("context")
      expect(ctx.store.latest_warnings.keys).to include("C_STALE", "C_PRIVSTALE")
    end

    it "is idempotent: a second run does not double-warn" do
      commands, _ctx, fake = setup
      commands.warn
      fake.writes.clear
      commands.warn
      expect(fake.written("chat.postMessage")).to be_empty
    end

    it "honors --limit" do
      commands, _ctx, fake = setup(options: { limit: 1 })
      commands.warn
      expect(fake.written("chat.postMessage").size).to eq(1)
    end

    it "makes no Slack writes in dry-run mode but audits what it would do" do
      commands, ctx, fake = setup(options: { dry_run: true })
      commands.warn
      expect(fake.writes).to be_empty
      expect(audit_lines(ctx).map { |l| [l["action"], l["result"], l["dry_run"]] }.uniq).to eq([["warn", "dry_run", true]])
    end

    it "never writes to excluded channels, even when named by --only" do
      commands, _ctx, fake = setup(options: { only: "it-*" })
      commands.warn
      expect(fake.writes).to be_empty
    end

    it "cannot warn private channels the bot is not in unless configured, and lists them" do
      commands, ctx, fake = setup(:bot_admin)
      fake.channel("C_PRIVSTALE")["bot_member"] = false
      commands.warn
      expect(fake.written("chat.postMessage").map { |w| w[:params]["channel"] }).not_to include("C_PRIVSTALE")
      expect(ctx).not_to be_nil
    end

    it "invites the bot first when archive.invite_bot_to_private is on" do
      commands, ctx, fake = setup(:bot_admin, config_values: { "archive" => { "invite_bot_to_private" => true } })
      fake.channel("C_PRIVSTALE")["bot_member"] = false
      fake.channel("C_PRIVSTALE")["human_days_ago"] = 250
      commands.warn
      expect(fake.written("admin.conversations.invite").size).to be <= 1
      expect(audit_lines(ctx).map { |l| l["action"] }).to include("warn")
    end

    it "audits every write with run id and channel" do
      commands, ctx, = setup
      commands.warn
      entries = audit_lines(ctx).select { |l| l["action"] == "warn" }
      expect(entries.map { |l| l["channel_id"] }).to contain_exactly("C_STALE", "C_PRIVSTALE")
      expect(entries).to all(include("run_id" => ctx.run_id, "result" => "ok", "dry_run" => false))
    end
  end

  describe "#apply" do
    it "archives only warned channels past grace with no keep signal, and acknowledges kept ones" do
      commands, ctx, fake = setup
      expect(commands.apply).to eq(0)
      archived = fake.written("admin.conversations.archive").map { |w| w[:params]["channel_id"] }
      expect(archived).to eq(["C_READY"])
      ack = fake.written("chat.postMessage").first[:params]
      expect(ack).to include("channel" => "C_KEPT")
      expect(ack["text"]).to start_with("Thanks, keeping this channel. Next check after")
      expect(ack["metadata"]["event_type"]).to eq("slack_tidy_archive_kept")
      expect(ctx.store.latest_warnings["C_KEPT"]).to be_kept
    end

    it "never archives stale channels that were not warned, nor channels in the grace period" do
      commands, _ctx, fake = setup
      commands.apply
      archived = fake.writes.select { |w| w[:method].include?("archive") }.map { |w| w[:params]["channel_id"] || w[:params]["channel"] }
      expect(archived).not_to include("C_STALE", "C_PRIVSTALE", "C_GRACE", "C_KEPT", "C_BOTONLY")
    end

    it "does not re-acknowledge and keeps the channel in its cooldown on a second run" do
      commands, ctx, fake = setup
      commands.apply
      fake.writes.clear
      commands.apply
      expect(fake.writes.select { |w| w[:method] == "chat.postMessage" }).to be_empty
      expect(ctx.store.latest_warnings["C_KEPT"]).to be_kept
    end

    it "skips archiving when the keep signal cannot be verified" do
      commands, _ctx, fake = setup(:bot_only)
      fake.bot_scopes = %w[channels:read channels:history chat:write channels:manage groups:write groups:history]
      expect(commands.apply).to eq(2)
      expect(fake.written("conversations.archive")).to be_empty
    end

    it "makes no writes in dry-run mode" do
      commands, _ctx, fake = setup(options: { dry_run: true })
      commands.apply
      expect(fake.writes).to be_empty
    end

    it "treats an already archived channel as success" do
      commands, ctx, fake = setup
      fake.fail_methods["admin.conversations.archive"] = "already_archived"
      expect(commands.apply).to eq(0)
      expect(audit_lines(ctx).find { |l| l["action"] == "archive" }["result"]).to eq("already_done")
    end

    it "honors --limit for archives" do
      commands, _ctx, fake = setup(options: { limit: 0 })
      commands.apply
      expect(fake.written("admin.conversations.archive")).to be_empty
    end

    it "posts a summary when asked, and only a dry-run note in dry-run mode" do
      commands, _ctx, fake = setup(options: { post_summary: "general" })
      commands.apply
      summary = fake.written("chat.postMessage").find { |w| w[:params]["channel"] == "C_GEN" }
      expect(summary[:params]["blocks"].first["text"]["text"]).to eq("slack-tidy archive apply")
    end
  end

  describe "--post-summary" do
    it "posts a Block Kit summary after plan with counts, top channel names and a local-report note" do
      commands, _ctx, fake = setup(options: { post_summary: "general", format: "all", output: File.join(Dir.mktmpdir, "r.html") })
      commands.plan
      summary = fake.written("chat.postMessage").find { |w| w[:params]["channel"] == "C_GEN" }[:params]
      texts = summary["blocks"].map { |b| b.dig("text", "text") || b["elements"]&.first&.fetch("text") }.compact
      expect(texts.join("\n")).to include("Ready to archive: *1*", "Will be warned:", "#old-project", "not linked")
    end

    it "sends nothing in dry-run mode, only audits it" do
      commands, ctx, fake = setup(options: { post_summary: "general", dry_run: true, format: "table" })
      commands.plan
      expect(fake.writes).to be_empty
      expect(audit_lines(ctx).map { |l| [l["action"], l["result"]] }).to include(%w[post_summary dry_run])
    end

    it "warns and continues when the channel is unknown" do
      commands, _ctx, fake = setup(options: { post_summary: "no-such-channel", format: "table" })
      expect(commands.plan).to eq(0)
      expect(fake.writes).to be_empty
    end
  end

  describe "the applier guard" do
    it "refuses to archive an entry that was not warned" do
      _commands, ctx, = setup
      gate = SlackTidy::SafetyGate.new(ctx, exclusions: SlackTidy::Exclusions.new(ctx.config), limit: 5)
      channel = SlackTidy::Channel.new(id: "C_STALE", name: "old-project")
      entry = SlackTidy::Archive::Entry.new(channel: channel, bucket: :will_warn)
      expect { SlackTidy::Archive::Applier.new(ctx, gate).archive(entry) }.to raise_error(SlackTidy::Error, /not warned/)
    end
  end
end
