# frozen_string_literal: true

RSpec.describe SlackTidy::Merge::Sampler do
  describe ".clean" do
    it "replaces mentions and shortens URLs to their domain" do
      text = "hi <@U123ABC> and <@U9|bob>, see <https://docs.example.com/a/b?x=1|the docs> or https://other.test/p <#C123|general> <!here>"
      expect(described_class.clean(text, 500)).to eq("hi @user and @user, see docs.example.com or other.test #general @here")
    end

    it "trims long messages" do
      expect(described_class.clean("a" * 600, 100).length).to eq(100)
    end
  end

  it "caps the sample, hashes it, and counts messages per week" do
    ctx = build_context(config_values: { "merge" => { "sample_messages" => 3 } })
    messages = Array.new(10) { |i| { "ts" => format("%.6f", ctx.now.to_f - (i * 86_400 * 8)), "text" => "msg #{i}", "user" => "U1" } }
    history = instance_double(SlackTidy::Slack::History)
    allow(history).to receive(:recent).and_return(SlackTidy::Slack::History::Result.new(messages: messages, source: "test", more: false))
    allow(ctx).to receive(:capabilities).and_return(instance_double(SlackTidy::Capabilities, bot_user_id: "U_TIDY", bot_id: "B_TIDY"))
    sample = described_class.new(ctx, history: history).fetch(SlackTidy::Channel.new(id: "C1", name: "x"))
    expect(sample.messages).to eq(["msg 0", "msg 1", "msg 2"])
    expect(sample.sample_hash).to match(/\A\h{64}\z/)
    expect(sample.weekly.size).to eq(13)
    expect(sample.last_ts).to eq(messages.first["ts"])
    cleanup_tmp
  end
end
