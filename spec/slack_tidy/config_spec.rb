# frozen_string_literal: true

RSpec.describe SlackTidy::Config do
  let(:dir) { Dir.mktmpdir }
  let(:file) { File.join(dir, "slack-tidy.yml") }

  after { FileUtils.remove_entry(dir) }

  def load_config(env: {}, cli: {}, yaml: nil)
    File.write(file, yaml) if yaml
    described_class.load(path: yaml ? file : nil, env: env, cli: cli)
  end

  it "uses defaults when nothing is set" do
    expect(load_config["archive.grace_days"]).to eq(7)
  end

  it "lets the config file override defaults" do
    config = load_config(yaml: "archive:\n  grace_days: 14\n")
    expect(config["archive.grace_days"]).to eq(14)
    expect(config["archive.inactive_days"]).to eq(90)
  end

  it "lets env vars override the file" do
    config = load_config(yaml: "archive:\n  grace_days: 14\n", env: { "SLACK_TIDY_ARCHIVE_GRACE_DAYS" => "21" })
    expect(config["archive.grace_days"]).to eq(21)
  end

  it "lets CLI flags override env vars" do
    config = load_config(env: { "SLACK_TIDY_LIMIT" => "10" }, cli: { "limit" => 5 })
    expect(config.write_limit).to eq(5)
  end

  it "coerces booleans, lists and deep keys from env" do
    config = load_config(env: { "SLACK_TIDY_EXCLUSIONS_NAMES" => "a-*, b-*",
                                "SLACK_TIDY_CLEANUP_RULES_ZERO_MEMBER_PRIVATE_ENABLED" => "false" })
    expect(config["exclusions.names"]).to eq(%w[a-* b-*])
    expect(config["cleanup.rules.zero_member_private.enabled"]).to be(false)
  end

  it "reads the path from SLACK_TIDY_CONFIG" do
    File.write(file, "archive:\n  inactive_days: 30\n")
    config = described_class.load(env: { "SLACK_TIDY_CONFIG" => file })
    expect(config["archive.inactive_days"]).to eq(30)
  end

  it "rejects invalid values with a config error" do
    expect { load_config(env: { "SLACK_TIDY_ARCHIVE_GRACE_DAYS" => "soon" }) }
      .to raise_error(SlackTidy::ConfigError, /grace_days/)
  end

  it "rejects a missing explicit config file" do
    expect { described_class.load(path: File.join(dir, "nope.yml"), env: {}) }.to raise_error(SlackTidy::ConfigError)
  end

  it "parses durations" do
    expect(described_class.parse_duration("24h")).to eq(86_400)
    expect(described_class.parse_duration("30m")).to eq(1800)
    expect { described_class.parse_duration("soon") }.to raise_error(SlackTidy::ConfigError)
  end

  it "masks secret-looking keys in the effective view" do
    config = described_class.new(values: { "api_token" => "abc", "name" => "x" })
    expect(config.effective).to include("api_token" => "[REDACTED]", "name" => "x", "data_dir" => ".slack-tidy")
  end
end
