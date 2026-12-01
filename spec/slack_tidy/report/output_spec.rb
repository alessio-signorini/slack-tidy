# frozen_string_literal: true

RSpec.describe SlackTidy::Report::Output do
  after { cleanup_tmp }

  let(:report) do
    { group: "archive", title: "Archive plan", command: "archive plan", generated_at: "2026-01-01T00:00:00Z", dry_run: false, degraded: false,
      notes: [], team_id: "T1", team_name: "Example", capabilities: {}, config_summary: {}, llm_provider: nil, counts: {},
      buckets: [{ id: :ready, title: "Ready", description: "d", rows: [{ channel_id: "C1", name: "x", private: false }] }] }
  end

  def emit(options, json: false)
    ctx = build_context(options: { json: json })
    out = StringIO.new
    allow(ctx).to receive_messages(out: out)
    allow(ctx).to receive(:emit_json) { |data| out.puts(JSON.generate(data)) }
    described_class.new(ctx, options).emit(report)
    [ctx, out.string]
  end

  it "prints the table and writes the HTML file by default" do
    path = File.join(Dir.mktmpdir, "r", "report.html")
    _ctx, out = emit({ output: path })
    expect(out).to include("Ready (1)")
    expect(File.read(path)).to include("<!DOCTYPE html>")
  end

  it "writes only the requested format" do
    path = File.join(Dir.mktmpdir, "only.html")
    _ctx, out = emit({ format: "html", output: path })
    expect(out).to eq("")
    expect(File.exist?(path)).to be(true)
    _ctx, out = emit({ format: "table", output: File.join(Dir.mktmpdir, "none.html") })
    expect(out).to include("Ready")
  end

  it "prints JSON only with --json, regardless of --format" do
    path = File.join(Dir.mktmpdir, "never.html")
    _ctx, out = emit({ format: "all", output: path }, json: true)
    expect(JSON.parse(out)["group"]).to eq("archive")
    expect(File.exist?(path)).to be(false)
  end

  it "defaults the HTML path to reports/<group>-<timestamp>.html in the configured directory" do
    ctx = build_context(options: {}, config_values: { "reports_dir" => File.join(Dir.mktmpdir, "reports") })
    allow(ctx).to receive_messages(out: StringIO.new)
    described_class.new(ctx, { format: "html" }).emit(report)
    expect(Dir.glob(File.join(ctx.config.reports_dir, "archive-*.html")).size).to eq(1)
  end
end
