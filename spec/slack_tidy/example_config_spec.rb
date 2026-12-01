# frozen_string_literal: true

RSpec.describe "slack-tidy.example.yml" do
  let(:path) { File.expand_path("../../slack-tidy.example.yml", __dir__) }
  let(:text) { File.read(path) }

  def leaf_keys(hash, prefix = [])
    hash.flat_map do |key, value|
      value.is_a?(Hash) && !value.empty? ? leaf_keys(value, prefix + [key]) : [(prefix + [key]).join(".")]
    end
  end

  it "loads as an empty config, so every option falls back to its default" do
    expect(SlackTidy::Config.load(path: path, env: {})["archive.grace_days"]).to eq(7)
  end

  it "documents every config key, with its default" do
    missing = leaf_keys(SlackTidy::Config::DEFAULTS).reject { |key| text.match?(/^\s*#\s*#{Regexp.escape(key.split('.').last)}:/) }
    expect(missing).to be_empty
  end

  it "still works when every commented option is switched on" do
    uncommented = text.lines.map { |l| l.sub(/\A(\s*)# (\s*\S+:.*)\z/, '\1\2') }.join
    Dir.mktmpdir do |dir|
      file = File.join(dir, "all.yml")
      File.write(file, uncommented)
      config = SlackTidy::Config.load(path: file, env: {})
      expect(config["archive.inactive_days"]).to eq(90)
      expect(config["merge.weights.name_similarity"]).to eq(0.15)
      expect(config["exclusions.names"]).to include("it-*")
    end
  end
end
