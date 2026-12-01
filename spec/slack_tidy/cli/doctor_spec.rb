# frozen_string_literal: true

RSpec.describe SlackTidy::CLI::Doctor do
  after { cleanup_tmp }

  def run_doctor(profile, options: {}, env: {})
    FakeSlack.new(profile: profile).install unless profile.nil?
    ctx = build_context(profile: profile || :bot_only, options: options, env: env)
    out = StringIO.new
    allow(ctx).to receive_messages(out: out, llm_status: { status: :available })
    allow(ctx).to receive(:emit_json) { |data| out.puts(JSON.generate(data)) }
    [described_class.new(ctx).call, out.string]
  end

  it "exits 0 with full capabilities" do
    code, out = run_doctor(:full)
    expect(code).to eq(0)
    expect(out).to include("All capabilities available")
  end

  it "exits 2 for degraded permissions and explains the fix" do
    code, out = run_doctor(:bot_admin)
    expect(code).to eq(2)
    expect(out).to include("Discovery API").and include("SLACK_DISCOVERY_TOKEN")
  end

  it "exits 2 for a bot-only setup" do
    expect(run_doctor(:bot_only).first).to eq(2)
  end

  it "masks proxy credentials" do
    _code, out = run_doctor(:full, env: { "SLACK_PROXY" => "http://user:hunter2@proxy:3128" })
    expect(out).to include("user:***@proxy").and not_include("hunter2")
  end

  it "emits JSON with the capability matrix" do
    _code, out = run_doctor(:full, options: { json: true })
    data = JSON.parse(out)
    expect(data["capabilities"]["admin"]["status"]).to eq("available")
    expect(data["features"].size).to eq(7)
  end

  it "raises a config error when there are no credentials" do
    ctx = build_context(profile: :bot_only)
    allow(ctx.client).to receive(:roles).and_return([])
    expect { described_class.new(ctx).call }.to raise_error(SlackTidy::ConfigError, /No Slack credentials/)
  end
end
