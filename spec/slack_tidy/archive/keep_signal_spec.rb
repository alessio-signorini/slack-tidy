# frozen_string_literal: true

RSpec.describe SlackTidy::Archive::KeepSignal do
  after { cleanup_tmp }

  def check(profile, id, setup: nil)
    fake = FakeSlack.new(profile: profile).install
    setup&.call(fake)
    ctx = build_context(profile: profile, now: fake.now)
    channel = SlackTidy::Channel.new(id: id, name: id)
    warning = SlackTidy::Warning.new(channel_id: id, message_ts: fake.ts(fake.channel(id).dig("warning", "days_ago")),
                                     warned_at: fake.now - (10 * 86_400), archive_after: fake.now - 86_400)
    described_class.new(ctx.client, ctx.capabilities).check(channel, warning)
  end

  it "finds no keep signal when nobody reacted, replied or posted" do
    expect(check(:bot_only, "C_READY")).to have_attributes(status: :none)
  end

  it "detects a human reaction" do
    result = check(:bot_only, "C_KEPT")
    expect(result).to be_keep
    expect(result.reasons).to include("reaction from U2")
  end

  it "detects a human reply in the thread" do
    result = check(:bot_only, "C_READY", setup: ->(fake) { fake.channel("C_READY")["warning"]["replies"] = ["U3"] })
    expect(result.reasons).to include("thread reply from U3")
  end

  it "detects a human message in the channel after the warning" do
    result = check(:bot_only, "C_READY", setup: ->(fake) { fake.channel("C_READY")["human_days_ago"] = 1 })
    expect(result.reasons).to include(a_string_matching(/message from U1 after the warning/))
  end

  it "does not count slack-tidy's own reaction or reply as a keep signal" do
    result = check(:bot_only, "C_READY", setup: lambda { |fake|
      fake.channel("C_READY")["warning"]["reactions"] = ["U_TIDY"]
      fake.channel("C_READY")["warning"]["replies"] = ["U_TIDY"]
    })
    expect(result).to be_none
  end

  it "is unknown, not 'none', when it cannot verify" do
    result = check(:bot_only, "C_READY", setup: ->(fake) { fake.bot_scopes = %w[channels:read chat:write] })
    expect(result).to be_unknown
  end

  it "falls back to Discovery when the bot cannot read the channel" do
    result = check(:full, "C_KEPT", setup: ->(fake) { fake.fail_methods["reactions.get"] = "not_in_channel" })
    expect(result).to be_keep
  end
end
