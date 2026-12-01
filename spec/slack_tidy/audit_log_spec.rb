# frozen_string_literal: true

RSpec.describe SlackTidy::AuditLog do
  it "appends one JSON line per action with the dry-run flag" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "sub", "audit.jsonl")
      log = described_class.new(path: path, run_id: "r1", dry_run: true)
      log.record(action: "archive", result: "ok", channel_id: "C1", channel_name: "old")
      log.record(action: "warn", result: "skipped", channel_id: "C2")
      lines = File.readlines(path).map { |l| JSON.parse(l) }
      expect(lines.map { |l| l["action"] }).to eq(%w[archive warn])
      expect(lines.first).to include("run_id" => "r1", "channel_id" => "C1", "dry_run" => true)
    end
  end

  it "rejects unknown actions" do
    log = described_class.new(path: "/nonexistent/x", run_id: "r")
    expect { log.record(action: "explode", result: "ok") }.to raise_error(ArgumentError)
  end
end
