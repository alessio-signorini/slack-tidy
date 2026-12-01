# frozen_string_literal: true

RSpec.describe SlackTidy::Exclusions do
  let(:config) { SlackTidy::Config.load(env: {}, cli: { "exclusions" => { "ids" => ["C9"], "min_members" => 500 } }) }

  def channel(**attrs) = SlackTidy::Channel.new(id: "C1", name: "plain", member_count: 3, **attrs)

  it "excludes the default channel, shared channels, name globs, IDs and very large channels, with reasons" do
    exclusions = described_class.new(config)
    expect(exclusions.reason(channel(is_general: true))).to include("default channel")
    expect(exclusions.reason(channel(is_shared: true))).to include("Slack Connect")
    expect(exclusions.reason(channel.tap { |c| c.name = "IT-help" })).to include("it-*")
    expect(exclusions.reason(channel.tap { |c| c.id = "C9" })).to include("exclusions.ids")
    expect(exclusions.reason(channel.tap { |c| c.member_count = 800 })).to include("800 members")
    expect(exclusions.reason(channel)).to be_nil
  end

  it "applies --exclude and --only" do
    exclusions = described_class.new(config, only: "pla*", exclude: "plain")
    expect(exclusions.included?(channel)).to be(true)
    expect(exclusions.included?(channel.tap { |c| c.name = "other" })).to be(false)
    expect(exclusions.reason(channel)).to include("--exclude")
  end
end
