# frozen_string_literal: true

RSpec.describe SlackTidy::CLI do
  let!(:fake) { FakeSlack.new(profile: :full).install }
  let(:dir) { Dir.mktmpdir }

  before do
    env = ENV.to_h.merge(FakeSlack.env(:full)).merge("SLACK_TIDY_DATA_DIR" => dir, "NO_COLOR" => "1")
    env.delete("SLACK_TIDY_CONFIG")
    stub_const("ENV", env)
  end

  after { FileUtils.remove_entry(dir) }

  def run_cli(*args)
    out = StringIO.new
    err = StringIO.new
    $stdout = out
    $stderr = err
    code = begin
      described_class.run(args)
      0
    rescue SystemExit => e
      e.status
    end
    [out.string, err.string, code]
  ensure
    $stdout = STDOUT
    $stderr = STDERR
  end

  it "plans with --json, putting only JSON on stdout" do
    out, _err, code = run_cli("archive", "plan", "--json")
    expect(code).to eq(0)
    expect(JSON.parse(out)).to include("group" => "archive", "counts" => a_hash_including("ready" => 1))
  end

  it "passes --only and --exclude through to the plan" do
    out, = run_cli("archive", "plan", "--json", "--only", "*stale*", "--exclude", "kept-*")
    buckets = JSON.parse(out)["buckets"].to_h { |b| [b["id"], b["rows"].map { |r| r["name"] }] }
    expect(buckets.values.flatten).to contain_exactly("warned-stale", "grace-stale", "kept-stale")
    expect(buckets["excluded"]).to eq(["kept-stale"])
  end

  it "writes nothing with --dry-run, and says so" do
    out, err, code = run_cli("archive", "warn", "--dry-run", "--yes")
    expect([code, err]).to eq([0, ""])
    expect(out).to include("DRY RUN")
    expect(fake.writes).to be_empty
  end

  it "applies --limit from the command line" do
    run_cli("archive", "warn", "--yes", "--limit", "1")
    expect(fake.written("chat.postMessage").size).to eq(1)
  end

  it "applies the config file given with --config" do
    path = File.join(dir, "c.yml")
    File.write(path, "archive:\n  inactive_days: 10000\n")
    out, = run_cli("archive", "plan", "--json", "--config", path)
    expect(JSON.parse(out)["counts"]).to include("will_warn" => 0)
  end

  it "exits 4 when the user declines a confirmation" do
    allow($stdin).to receive(:tty?).and_return(false)
    _out, err, code = run_cli("archive", "warn")
    expect(code).to eq(4)
    expect(err).to include("--yes")
  end

  it "refuses --no-auto without a scan, with a hint, exit 1" do
    _out, err, code = run_cli("archive", "plan", "--no-auto")
    expect(code).to eq(1)
    expect(err).to include("No fresh archive scan").and include("Hint:")
  end

  it "runs cleanup apply --from end to end in dry-run" do
    csv = File.join(dir, "ids.csv")
    File.write(csv, "channel_id\nC_EMPTYPRIV\n")
    out, _err, code = run_cli("cleanup", "apply", "--from", csv, "--yes", "--dry-run")
    expect(code).to eq(0)
    expect(out).to include("would export and delete #empty-private")
    expect(fake.writes).to be_empty
  end

  it "prints a doctor report and the degraded exit code through the CLI" do
    out, _err, code = run_cli("doctor", "--json")
    expect(code).to eq(2).or eq(0)
    expect(JSON.parse(out)["capabilities"]["admin"]["status"]).to eq("available")
  end

  it "makes the merge stubs exit 0 and reports a missing config file as exit 3" do
    expect(run_cli("merge", "warn").last).to eq(0)
    expect(run_cli("archive", "plan", "--config", File.join(dir, "missing.yml")).last).to eq(3)
  end
end
