# frozen_string_literal: true

RSpec.describe SlackTidy::CLI do
  def run_cli(*args)
    out = StringIO.new
    $stdout = out
    code = begin
      described_class.run(args)
      0
    rescue SystemExit => e
      e.status
    end
    [out.string, code]
  ensure
    $stdout = STDOUT
  end

  it "lists every command in help, split into command groups and standalone commands" do
    out, = run_cli("help")
    expect(out).to include("archive", "merge", "cleanup", "cache", "doctor", "version")
    groups, singles = out.split("Commands:")
    expect(groups).to match(/Usage: \S+ COMMAND \[SUBCOMMAND\] \[OPTIONS\]/)
    expect(groups).to include("Command groups:", "archive SUBCOMMAND", "merge SUBCOMMAND", "cleanup SUBCOMMAND", "cache SUBCOMMAND")
    expect(singles).to include("doctor", "help [COMMAND] [SUBCOMMAND]", "version")
    expect(singles).not_to include("SUBCOMMAND  #")
    # The program name is not repeated on every line.
    expect(out.lines.grep(/^  \S*(slack-tidy|rspec) /)).to be_empty
  end

  it "lists the subcommands of each group compactly, without repeating the program and group names" do
    out, = run_cli("archive", "help")
    expect(out).to match(/Usage: \S+ archive SUBCOMMAND \[OPTIONS\]/)
    expect(out).to include("Subcommands:", "scan", "plan", "warn", "apply")
    expect(out.lines.grep(/^  \S*(slack-tidy|rspec) /)).to be_empty
    expect(out.lines.grep(/^  archive /)).to be_empty
    out, = run_cli("cleanup", "help")
    expect(out).to include("scan", "plan", "apply")
  end

  it "shows examples for a subcommand with `help <group> <command>`" do
    out, = run_cli("help", "cleanup", "apply")
    expect(out).to include("slack-tidy cleanup apply --from ids.csv", "--skip-export")
  end

  it "prints the version" do
    out, = run_cli("version")
    expect(out).to include(SlackTidy::VERSION)
  end

  it "makes the merge v2 stubs exit 0" do
    expect(run_cli("merge", "warn").last).to eq(0)
    expect(run_cli("merge", "apply").last).to eq(0)
  end

  it "passes global flags given after a subcommand through to it" do
    Dir.mktmpdir do |dir|
      out, = run_cli("cache", "info", "--json", "--config", File.join(dir, "missing.yml"))
      expect(out).to eq("")
      File.write(File.join(dir, "c.yml"), "data_dir: #{dir}\n")
      out, = run_cli("cache", "info", "--json", "--config", File.join(dir, "c.yml"))
      expect(JSON.parse(out)).to include("schema_version" => SlackTidy::Cache::SCHEMA_VERSION)
    end
  end

  it "exits 3 on configuration errors" do
    expect(run_cli("version", "--config", "/nonexistent.yml").last).to eq(0)
    expect(run_cli("cache", "info", "--config", "/nonexistent.yml").last).to eq(3)
  end
end
