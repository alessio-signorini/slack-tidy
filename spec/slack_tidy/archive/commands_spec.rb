# frozen_string_literal: true

RSpec.describe SlackTidy::Archive::Commands do
  after { cleanup_tmp }

  def run_plan(profile, options = {})
    fake = FakeSlack.new(profile: profile).install
    ctx = build_context(profile: profile, options: options, now: fake.now)
    out = StringIO.new
    allow(ctx).to receive(:out).and_return(out)
    allow(ctx).to receive(:emit_json) { |data| out.puts(JSON.pretty_generate(data)) }
    [described_class.new(ctx).plan, out.string, fake]
  end

  it "prints a capability header and a table, exiting 0 with full capabilities" do
    code, out, = run_plan(:full, format: "table")
    expect(code).to eq(0)
    expect(out).to include("✓ Bot token", "Ready to archive (1)", "warned-stale")
  end

  it "exits 2 and explains what is missing when degraded" do
    code, out, = run_plan(:bot_only, format: "table")
    expect(code).to eq(2)
    expect(out).to include("⚠ Admin token", "SLACK_ADMIN_TOKEN", "private channels limited")
  end

  it "emits complete JSON with --json" do
    code, out, = run_plan(:full, json: true)
    data = JSON.parse(out)
    expect(code).to eq(0)
    expect(data["counts"]).to include("ready" => 1, "will_warn" => 2, "grace" => 1)
    expect(data["buckets"].find { |b| b["id"] == "bot_only" }["rows"].first).to include("bot_names" => ["ci-bot"])
  end

  it "fails with a hint under --no-auto when there is no fresh scan" do
    expect { run_plan(:full, format: "table", auto: false) }.to raise_error(SlackTidy::Error, /No fresh archive scan/)
  end

  it "makes no write calls while planning" do
    _code, _out, fake = run_plan(:full, format: "table")
    expect(fake.calls).not_to be_empty
    expect(fake.writes).to be_empty
  end
end
