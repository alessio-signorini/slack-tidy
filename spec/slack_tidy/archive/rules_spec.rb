# frozen_string_literal: true

RSpec.describe SlackTidy::Archive::Rules do
  let(:config) { SlackTidy::Config.load(env: {}) }
  let(:now) { Time.utc(2026, 6, 1) }

  def activity(message: nil, human: nil, bot: nil, **extra)
    ago = ->(days) { days && (now.to_f - (days * 86_400)) }
    SlackTidy::Activity.new(channel_id: "C1", last_message_ts: ago.call(message), last_human_ts: ago.call(human),
                            last_bot_ts: ago.call(bot), unknown: false, human_unknown: false, **extra)
  end

  describe ".stale_kind" do
    it "classifies by the thresholds" do
      expect(described_class.stale_kind(activity(message: 10, human: 10), config, now)).to be_nil
      expect(described_class.stale_kind(activity(message: 91, human: 91), config, now)).to eq(:inactive)
      expect(described_class.stale_kind(activity(message: 90, human: 90), config, now)).to eq(:inactive)
      expect(described_class.stale_kind(activity(message: 89, human: 89), config, now)).to be_nil
    end

    it "finds bot-only channels: bots recent, humans silent" do
      expect(described_class.stale_kind(activity(message: 1, human: 120, bot: 1), config, now)).to eq(:bot_only)
      expect(described_class.stale_kind(activity(message: 1, human: nil, bot: 1), config, now)).to eq(:bot_only)
      expect(described_class.stale_kind(activity(message: 1, human: 5, bot: 1), config, now)).to be_nil
    end

    it "is unknown without data, and never bot-only when human silence cannot be proven" do
      expect(described_class.stale_kind(SlackTidy::Activity.unknown("C1"), config, now)).to eq(:unknown)
      expect(described_class.stale_kind(nil, config, now)).to eq(:unknown)
      unproven = activity(message: 1, human: nil, bot: 1, human_unknown: true)
      expect(described_class.stale_kind(unproven, config, now)).to be_nil
    end

    it "treats a channel with no messages at all as inactive" do
      expect(described_class.stale_kind(activity, config, now)).to eq(:inactive)
    end

    it "honors configured thresholds" do
      short = SlackTidy::Config.load(env: {}, cli: { "archive" => { "inactive_days" => 30 } })
      expect(described_class.stale_kind(activity(message: 31, human: 31), short, now)).to eq(:inactive)
    end
  end

  it "knows young channels" do
    young = SlackTidy::Channel.new(id: "C1", name: "x", created: (now - (5 * 86_400)).to_i)
    old = SlackTidy::Channel.new(id: "C2", name: "y", created: (now - (50 * 86_400)).to_i)
    expect(described_class.too_young?(young, config, now)).to be(true)
    expect(described_class.too_young?(old, config, now)).to be(false)
  end
end
