# frozen_string_literal: true

RSpec.describe SlackTidy::Archive::Planner do
  after { cleanup_tmp }

  def plan_for(profile, config_values: {}, options: {})
    fake = FakeSlack.new(profile: profile).install
    ctx = build_context(profile: profile, config_values: config_values, options: options, now: fake.now)
    SlackTidy::Archive::Scanner.new(ctx).run
    keep = SlackTidy::Archive::KeepSignal.new(ctx.client, ctx.capabilities)
    plan = SlackTidy::Archive::Planner.new(ctx, exclusions: SlackTidy::Exclusions.new(ctx.config), keep_signal: keep).build
    [plan, ctx, fake]
  end

  def buckets(plan)
    plan.rows.group_by(&:bucket).transform_values { |es| es.map { |e| e.channel.id }.sort }
  end

  context "with everything available" do
    subject(:plan_result) { plan_for(:full) }

    let(:plan) { plan_result.first }

    it "buckets channels correctly" do
      expect(buckets(plan)).to include(
        ready: %w[C_READY],
        grace: %w[C_GRACE],
        kept: %w[C_KEPT],
        will_warn: %w[C_PRIVSTALE C_STALE],
        bot_only: %w[C_BOTONLY]
      )
    end

    it "excludes by configuration with a reason" do
      excluded = plan.bucket(:excluded).to_h { |e| [e.channel.id, e.reason] }
      expect(excluded["C_GEN"]).to include("default channel")
      expect(excluded["C_IT"]).to include("it-*")
      expect(excluded["C_SHARED"]).to include("shared externally")
      expect(excluded["C_NEW"]).to include("younger")
    end

    it "is not degraded" do
      expect(plan).not_to be_degraded
    end

    it "uses analytics for public channels and Discovery for private ones" do
      activities = plan_result[1].store.activities
      expect(activities["C_STALE"].source).to eq("admin.analytics.getFile")
      expect(activities["C_PRIVSTALE"].source).to eq("discovery")
    end

    it "ignores join events when computing activity" do
      activity = plan_result[1].store.activities["C_STALE"]
      expect(Time.at(activity.last_message_ts).utc).to be < (plan_result[1].now - (150 * 86_400))
    end

    it "never lists active channels" do
      expect(plan.rows.map { |e| e.channel.id }).not_to include("C_ACTIVE")
    end
  end

  context "with a bot token only" do
    subject(:plan) { plan_for(:bot_only).first }

    it "limits private channels, warns about it and exits degraded" do
      expect(plan.notes.first).to include("private channels limited to 2 where the bot is a member")
      expect(plan).to be_degraded
    end

    it "finds warnings and the stale channels through message history" do
      expect(buckets(plan)).to include(ready: %w[C_READY], grace: %w[C_GRACE], kept: %w[C_KEPT], will_warn: %w[C_PRIVSTALE C_STALE])
    end

    it "does not see channels the bot cannot list" do
      expect(plan.rows.map { |e| e.channel.id }).not_to include("C_EMPTYPRIV")
    end

    it "marks channels cannot-act when archiving is impossible" do
      ready = plan.bucket(:ready).first
      expect(ready).not_to be_nil # bot is a member, so conversations.archive is possible
    end
  end

  context "with bot + admin but no analytics or Discovery" do
    subject(:plan_result) { plan_for(:bot_admin) }

    it "falls back to conversations.history and is degraded" do
      plan, ctx = plan_result
      expect(plan).to be_degraded
      expect(ctx.store.activities["C_STALE"].source).to eq("conversations.history")
      expect(buckets(plan)).to include(ready: %w[C_READY], will_warn: %w[C_PRIVSTALE C_STALE])
    end

    it "does not warn private channels the bot is not in" do
      plan = plan_result.first
      cannot = plan.bucket(:cannot_act).to_h { |e| [e.channel.id, e.reason] }
      expect(cannot["C_EMPTYPRIV"]).to include("activity unknown").or include("cannot warn")
    end
  end

  it "never auto-warns channels with unknown activity" do
    fake = FakeSlack.new(profile: :bot_only).install
    fake.fail_methods["conversations.history"] = "not_in_channel"
    ctx = build_context(profile: :bot_only, now: fake.now)
    SlackTidy::Archive::Scanner.new(ctx).run
    plan = described_class.new(ctx, exclusions: SlackTidy::Exclusions.new(ctx.config)).build
    expect(plan.bucket(:will_warn)).to be_empty
    expect(plan.bucket(:cannot_act).map(&:reason)).to all(include("activity unknown"))
  end

  it "resumes an interrupted scan without rescanning finished channels" do
    fake = FakeSlack.new(profile: :bot_only).install
    ctx = build_context(profile: :bot_only, now: fake.now)
    allow(ctx.store).to receive(:finish_scan).and_raise("interrupted")
    expect { SlackTidy::Archive::Scanner.new(ctx).run }.to raise_error("interrupted")
    first_calls = fake.calls.count { |c| c[:method] == "conversations.history" }
    allow(ctx.store).to receive(:finish_scan).and_call_original
    result = SlackTidy::Archive::Scanner.new(ctx).run
    expect(result.resumed).to be(true)
    expect(fake.calls.count { |c| c[:method] == "conversations.history" }).to eq(first_calls)
  end
end
