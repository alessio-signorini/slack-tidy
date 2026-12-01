# frozen_string_literal: true

RSpec.describe SlackTidy::Report::HtmlRenderer do
  after { cleanup_tmp }

  def json_report(command_class, method, profile: :full, llm: nil, workspace: nil, options: {})
    fake = FakeSlack.new(profile: profile, workspace: workspace).install
    ctx = build_context(profile: profile, options: { json: true }.merge(options), now: fake.now)
    captured = nil
    allow(ctx).to receive(:emit_json) { |data| captured = data }
    allow(ctx).to receive_messages(llm: llm || SlackTidy::LLM::NullClient.new,
                                   llm_status: { status: :available, detail: { provider: "fake", models: { fast: "f", smart: "s" } } }, out: StringIO.new)
    command_class.new(ctx).public_send(method)
    JSON.parse(JSON.generate(captured), symbolize_names: true)
  end

  def archive_html = described_class.render(json_report(SlackTidy::Archive::Commands, :plan))
  def cleanup_html = described_class.render(json_report(SlackTidy::Cleanup::Commands, :plan))

  def merge_html
    llm = FakeLLM.new do |tier:, user:, **|
      if tier == :fast
        name = user[/Channel: #(\S+)/, 1]
        { summary: "About #{name}", tags: %w[apollo], audience: "team", name_fits_content: name != "proj-apollo-dev", misuse_note: "off topic", low_evidence: false }
      else
        ids = JSON.parse(user)["channels"].map { |c| c["id"] }
        { recommendation: "merge", target_channel_id: ids.first, proposed_name: "apollo", sources: ids.drop(1), reason: "Same <project>", confidence: 0.8 }
      end
    end
    base = JSON.parse(File.read(File.expand_path("../../fixtures/slack/workspace.json", __dir__)))
    base["channels"] = [
      { "id" => "C_A", "name" => "proj-apollo", "created_days_ago" => 300, "members" => %w[U1 U2 U3 U4], "human_days_ago" => 2, "human_count" => 6 },
      { "id" => "C_B", "name" => "proj-apollo-dev", "created_days_ago" => 200, "members" => %w[U1 U2 U3], "human_days_ago" => 3, "human_count" => 6 },
      { "id" => "C_C", "name" => "proj-apollo-qa", "created_days_ago" => 200, "members" => %w[U1 U2 U5], "human_days_ago" => 3, "human_count" => 6 }
    ]
    described_class.render(json_report(SlackTidy::Merge::Commands, :plan, llm: llm, workspace: base))
  end

  [%i[archive_html archive], %i[cleanup_html cleanup], %i[merge_html merge]].each do |builder, group|
    context "with the #{group} report" do
      subject(:html) { send(builder) }

      it "is self-contained: no external requests besides Slack deep links" do
        urls = html.scan(%r{https?://[^\s"'<>)]+})
        expect(urls).to all(start_with("https://app.slack.com/client/T1/"))
        expect(html).not_to match(/<link\b|<script[^>]*\bsrc=|@import|url\(|<img\b|<iframe/i)
        expect(html.scan(/\b(?:src|href)="([^"]*)"/).flatten).to all(start_with("https://app.slack.com/client/"))
      end

      it "has light and dark mode, print styles, header badges and the LLM line" do
        expect(html).to include("prefers-color-scheme: dark", "@media print", "badge ok", "LLM:")
      end

      it "starts with a doctype and closes the document" do
        expect(html).to start_with("<!DOCTYPE html>")
        expect(html.strip).to end_with("</html>")
      end
    end
  end

  it "renders archive buckets with sortable tables, deep links and Copy IDs" do
    html = archive_html
    expect(html).to include("Ready to archive", "Will be warned", "Excluded", "table class=\"sortable\"", "Copy IDs")
    expect(html).to include("https://app.slack.com/client/T1/C_READY", "data-id=\"C_READY\"", "workspace default channel")
    expect(html).to include("Bots: ci-bot")
  end

  it "renders cleanup candidates and the --from hint" do
    html = cleanup_html
    expect(html).to include("data-id=\"C_EMPTYPRIV\"", "cleanup apply --from")
  end

  it "renders merge clusters with SVG heatmap, sparklines, shared tags and escaped text" do
    html = merge_html
    expect(html).to include("class=\"heat\"", "class=\"spark\"", "tag shared", "Same &lt;project&gt;", "Cluster 1", "Misused")
  end

  it "shows the dry-run banner" do
    report = json_report(SlackTidy::Archive::Commands, :plan, options: { dry_run: true })
    expect(described_class.render(report)).to include("DRY RUN")
  end

  it "draws a Venn diagram for a pair" do
    svg = SlackTidy::Report::Svg.venn("a", "b", 10, 6, 4)
    expect(svg).to include("<circle").and include(">6<").and include(">4<").and include(">2<")
    expect(SlackTidy::Report::Svg.venn("a", "b", 10, 6, nil)).to include("unknown")
  end

  it "escapes channel names" do
    report = json_report(SlackTidy::Archive::Commands, :plan)
    report[:buckets].first[:rows] << { channel_id: "CX", name: "<script>alert(1)</script>", private: false }
    html = described_class.render(report)
    expect(html).not_to include("<script>alert(1)")
    expect(html).to include("&lt;script&gt;alert(1)")
  end
end
