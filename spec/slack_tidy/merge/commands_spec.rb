# frozen_string_literal: true

RSpec.describe SlackTidy::Merge::Commands do
  after { cleanup_tmp }

  def workspace
    base = JSON.parse(File.read(File.expand_path("../../fixtures/slack/workspace.json", __dir__)))
    base["channels"] = [
      { "id" => "C_A", "name" => "proj-apollo", "created_days_ago" => 300, "members" => %w[U1 U2 U3 U4], "human_days_ago" => 2, "human_count" => 6 },
      { "id" => "C_B", "name" => "proj-apollo-dev", "created_days_ago" => 200, "members" => %w[U1 U2 U3], "human_days_ago" => 3, "human_count" => 6 },
      { "id" => "C_C", "name" => "team-lunch", "created_days_ago" => 200, "members" => %w[U8 U9], "human_days_ago" => 1, "human_count" => 6 },
      { "id" => "C_D", "name" => "release-notes", "created_days_ago" => 200, "members" => %w[U8 U9 U7], "human_days_ago" => 1, "human_count" => 6 }
    ]
    base
  end

  def profile_for(prompt)
    name = prompt[/Channel: #(\S+)/, 1]
    lunch = %w[team-lunch release-notes].include?(name)
    { summary: "About #{name}", tags: lunch ? %w[food lunch] : %w[apollo launch], audience: "team",
      name_fits_content: name != "release-notes", misuse_note: name == "release-notes" ? "Members only talk about lunch" : nil, low_evidence: false }
  end

  def judge_for(prompt)
    ids = JSON.parse(prompt)["channels"].map { |c| c["id"] }
    { recommendation: "merge", target_channel_id: ids.first, proposed_name: "proj-apollo", sources: ids.drop(1), reason: "Same project", confidence: 0.9 }
  end

  def fake_llm
    FakeLLM.new { |tier:, user:, **| tier == :fast ? profile_for(user) : judge_for(user) }
  end

  def setup(llm: fake_llm, options: {}, config_values: {}, profile: :full)
    fake = FakeSlack.new(profile: profile, workspace: workspace).install
    ctx = build_context(profile: profile, options: { format: "table" }.merge(options), config_values: config_values, now: fake.now)
    allow(ctx).to receive_messages(llm: llm, llm_status: { status: llm.null? ? :missing : :available, detail: { provider: "fake", models: {} } })
    out = StringIO.new
    allow(ctx).to receive_messages(out: out)
    allow(ctx).to receive(:emit_json) { |data| out.puts(JSON.pretty_generate(data)) }
    [described_class.new(ctx), ctx, out, fake]
  end

  it "finds the overlapping channels, judges them, and flags the misused one" do
    commands, _ctx, out = setup
    expect(commands.plan).to eq(0)
    expect(out.string).to include("MERGE as #proj-apollo", "confidence 90%", "proj-apollo-dev", "Same project",
                                  "Channels whose name does not fit their content (1)", "Members only talk about lunch")
  end

  it "sends the LLM only cleaned text, with mentions and URLs replaced" do
    llm = fake_llm
    commands, = setup(llm: llm)
    commands.plan
    fast = llm.requests.select { |r| r[:tier] == :fast }
    expect(fast).not_to be_empty
    expect(fast.map { |r| r[:messages].first[:content] }.join).to include("@user", "example.com").and not_include("<@U2>").and not_include("/x/y")
  end

  it "caches profiles so a second plan makes no fast-tier calls" do
    llm = fake_llm
    commands, = setup(llm: llm)
    commands.plan
    first = llm.requests.count { |r| r[:tier] == :fast }
    commands.plan
    expect(first).to eq(4)
    expect(llm.requests.count { |r| r[:tier] == :fast }).to eq(first)
  end

  it "keeps message text out of the cache by default and stores only a hash" do
    commands, ctx = setup
    commands.scan
    sample = ctx.store.merge_samples["C_A"]
    expect(sample[:sample_hash]).to match(/\A\h{64}\z/)
    expect(sample[:messages]).to be_nil
    expect(sample[:weekly].sum).to be_positive
  end

  it "stores messages when cache.store_messages is on" do
    commands, ctx = setup(config_values: { "cache" => { "store_messages" => true } })
    commands.scan
    expect(ctx.store.merge_samples["C_A"][:messages]).to include(a_string_matching(/@user/))
  end

  it "runs heuristic-only without an LLM, with a banner and exit 2" do
    commands, _ctx, out = setup(llm: SlackTidy::LLM::NullClient.new)
    expect(commands.plan).to eq(2)
    expect(out.string).to include("Heuristic only: no LLM configured", "proj-apollo-dev")
    expect(out.string).not_to include("Channels whose name does not fit")
  end

  it "retries an invalid judge reply once" do
    calls = 0
    llm = FakeLLM.new do |tier:, user:, **|
      next profile_for(user) if tier == :fast

      calls += 1
      calls == 1 ? { recommendation: "explode" } : judge_for(user)
    end
    commands, _ctx, out = setup(llm: llm)
    expect(commands.plan).to eq(0)
    expect(calls).to eq(3)
    expect(out.string).to include("MERGE")
  end

  it "marks a cluster llm_failed when the judge keeps failing, without crashing" do
    llm = FakeLLM.new { |tier:, user:, **| tier == :fast ? profile_for(user) : "garbage" }
    commands, _ctx, out = setup(llm: llm, options: { json: true })
    expect(commands.plan).to eq(0)
    cluster = JSON.parse(out.string)["clusters"].first
    expect(cluster).to include("llm_failed" => true, "recommendation" => nil)
  end

  it "rejects a judge that names channels outside the cluster" do
    llm = FakeLLM.new do |tier:, user:, **|
      tier == :fast ? profile_for(user) : judge_for(user).merge(target_channel_id: "C_NOPE")
    end
    commands, _ctx, out = setup(llm: llm, options: { json: true })
    commands.plan
    expect(JSON.parse(out.string)["clusters"].first["llm_failed"]).to be(true)
  end

  it "asks before running an analysis above the token threshold, and --yes skips the question" do
    commands, ctx, = setup(config_values: { "llm" => { "confirm_above_tokens" => 10 } }, options: { yes: false })
    allow(ctx).to receive_messages(interactive?: false)
    expect { commands.plan }.to raise_error(SlackTidy::Aborted)
    yes_commands, = setup(config_values: { "llm" => { "confirm_above_tokens" => 10 } }, options: { yes: true })
    expect(yes_commands.plan).to eq(0)
  end

  it "respects llm.max_channels_per_run" do
    llm = fake_llm
    commands, = setup(llm: llm, config_values: { "llm" => { "max_channels_per_run" => 2 } })
    commands.plan
    expect(llm.requests.count { |r| r[:tier] == :fast }).to eq(2)
  end

  it "excludes archive candidates from merge analysis" do
    ws_fake = FakeSlack.new(profile: :full).install
    ctx = build_context(options: { format: "table" }, now: ws_fake.now)
    allow(ctx).to receive(:llm).and_return(SlackTidy::LLM::NullClient.new)
    SlackTidy::Archive::Scanner.new(ctx).run
    channels, = SlackTidy::Merge.eligible_channels(ctx, SlackTidy::Exclusions.new(ctx.config))
    ids = channels.map(&:id)
    expect(ids).not_to include("C_STALE", "C_READY", "C_GRACE", "C_IT", "C_SHARED")
    expect(ids).to include("C_ACTIVE")
  end

  it "reports LLM usage in JSON" do
    commands, _ctx, out = setup(options: { json: true })
    commands.plan
    expect(JSON.parse(out.string)["llm"]["usage"]).to include("calls" => 6)
  end
end
