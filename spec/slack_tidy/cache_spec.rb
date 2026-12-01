# frozen_string_literal: true

RSpec.describe SlackTidy::Cache do
  let(:dir) { Dir.mktmpdir }
  let(:cache) { described_class.new(dir) }

  after do
    cache.close
    FileUtils.remove_entry(dir)
  end

  it "creates the schema and reports info" do
    info = cache.info
    expect(info[:schema_version]).to eq(described_class::SCHEMA_VERSION)
    expect(info[:rows]).to include("channels" => 0, "warnings" => 0, "llm_profiles" => 0)
  end

  it "clears all data" do
    cache.execute("INSERT INTO channels (id, scanned_at, source) VALUES ('C1', 'now', 'test')")
    cache.clear
    expect(cache.info[:rows]["channels"]).to eq(0)
  end
end
