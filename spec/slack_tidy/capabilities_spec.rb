# frozen_string_literal: true

RSpec.describe SlackTidy::Capabilities do
  after { cleanup_tmp }

  def probe(profile)
    FakeSlack.new(profile: profile).install
    ctx = build_context(profile: profile)
    described_class.probe(ctx.client, llm: { status: :available }, now: ctx.now)
  end

  it "reports a bot-only, non-Enterprise setup as degraded" do
    caps = probe(:bot_only)
    expect(caps.available?(:bot)).to be(true)
    expect(caps.status(:admin)).to eq(:missing)
    expect(caps.status(:analytics)).to eq(:missing)
    expect(caps.status(:discovery)).to eq(:missing)
    expect(caps.enterprise?).to be(false)
    expect(caps.degraded?(described_class::ARCHIVE_CAPS)).to be(true)
    expect(caps.bot_user_id).to eq("U_TIDY")
  end

  it "reports bot + admin without analytics or Discovery as degraded" do
    caps = probe(:bot_admin)
    expect(caps.available?(:admin)).to be(true)
    expect(caps.entries[:analytics].reason).to include("not_an_enterprise")
    expect(caps.problems(described_class::ARCHIVE_CAPS).map(&:name)).to eq(%i[analytics discovery])
  end

  it "reports everything available on a full setup" do
    caps = probe(:full)
    expect(caps.degraded?(described_class::ARCHIVE_CAPS)).to be(false)
    expect(caps.enterprise?).to be(true)
    expect(caps.features.map(&:status).uniq).to eq([:ok])
  end

  it "degrades features when scopes are missing" do
    fake = FakeSlack.new(profile: :bot_only)
    fake.bot_scopes = %w[channels:read chat:write]
    fake.install
    ctx = build_context(profile: :bot_only)
    caps = described_class.probe(ctx.client, llm: { status: :available }, now: ctx.now)
    by_name = caps.features.to_h { |f| [f.name, f.status] }
    expect(by_name["Activity (public)"]).to eq(:missing)
    expect(by_name["Verify keep signals"]).to eq(:missing)
    expect(caps.missing_scopes(:bot)).to include("channels:history", "reactions:read")
  end

  it "marks an invalid token as an error rather than crashing" do
    stub_request(:get, %r{slack\.com/api/auth.test}).to_return(body: '{"ok":false,"error":"invalid_auth"}')
    ctx = build_context(profile: :bot_only)
    caps = described_class.probe(ctx.client, llm: { status: :available }, now: ctx.now)
    expect(caps.status(:bot)).to eq(:error)
  end
end
