# frozen_string_literal: true

RSpec.describe SlackTidy::Slack::Classifier do
  let(:identity) { SlackTidy::Slack::Identity.new(user_id: "U_TIDY", bot_id: "B_TIDY") }

  def kind(message) = described_class.kind(message, identity)

  it "treats plain user messages and the allowed subtypes as human" do
    expect(kind("user" => "U1", "text" => "hi")).to eq(:human)
    %w[thread_broadcast file_share me_message].each { |sub| expect(kind("user" => "U1", "subtype" => sub)).to eq(:human) }
  end

  it "treats bot_id and bot_message as bot" do
    expect(kind("bot_id" => "B1", "text" => "x")).to eq(:bot)
    expect(kind("subtype" => "bot_message", "username" => "ci")).to eq(:bot)
  end

  it "ignores membership, topic and pin noise" do
    %w[channel_join channel_leave channel_topic channel_purpose channel_name channel_archive channel_unarchive
       pinned_item unpinned_item].each do |sub|
      expect(kind("user" => "U1", "subtype" => sub)).to eq(:ignored)
    end
  end

  it "ignores everything posted by slack-tidy itself, however it is recognized" do
    expect(kind("user" => "U_TIDY", "text" => "x")).to eq(:ignored)
    expect(kind("bot_id" => "B_TIDY", "text" => "x")).to eq(:ignored)
    expect(kind("user" => "U1", "metadata" => { "event_type" => "slack_tidy_archive_warning" })).to eq(:ignored)
    expect(kind("user" => "U1", "text" => "old #{described_class::MARKER}")).to eq(:ignored)
  end

  it "ignores other unknown subtypes" do
    expect(kind("user" => "U1", "subtype" => "reminder_add")).to eq(:ignored)
  end

  describe ".summarize" do
    it "tracks last human and bot activity, counts, bot names and uses latest_reply" do
      messages = [
        { "user" => "U1", "ts" => "100.0", "latest_reply" => "500.0" },
        { "bot_id" => "B1", "username" => "ci", "ts" => "300.0" },
        { "bot_id" => "B1", "username" => "ci", "ts" => "200.0" },
        { "user" => "U1", "subtype" => "channel_join", "ts" => "900.0" },
        { "user" => "U_TIDY", "ts" => "950.0" }
      ]
      summary = described_class.summarize(messages, identity)
      expect(summary.to_h).to include(last_message: 500.0, last_human: 500.0, last_bot: 300.0, human_count: 1, bot_count: 2, bot_names: ["ci"])
    end
  end
end
