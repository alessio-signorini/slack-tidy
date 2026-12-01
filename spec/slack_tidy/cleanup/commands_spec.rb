# frozen_string_literal: true

RSpec.describe SlackTidy::Cleanup::Commands do
  after { cleanup_tmp }

  def setup(profile = :full, options: {}, select: nil, typed: nil)
    fake = FakeSlack.new(profile: profile).install
    options = { export_dir: nil }.merge(options)
    ctx = build_context(profile: profile, options: options, now: fake.now)
    ctx.config.values["exports_dir"] = File.join(@tmp_dir, "exports")
    out = StringIO.new
    prompt = instance_double(TTY::Prompt)
    allow(prompt).to receive(:multi_select) do |*_args, **_opts, &block|
      menu = MenuStub.new([])
      block.call(menu)
      @offered = menu.choices.map { |_, c| c.channel.id }
      menu.choices.map(&:last).select { |c| select.nil? || select.include?(c.channel.id) }
    end
    allow(prompt).to receive(:ask) { |*| typed.respond_to?(:call) ? typed.call(@offered) : typed }
    allow(prompt).to receive(:yes?).and_return(true)
    allow(ctx).to receive_messages(out: out, interactive?: true, prompt: prompt)
    [described_class.new(ctx), ctx, fake, out]
  end

  def export_files(ctx) = Dir.glob(File.join(ctx.config.exports_dir, "*.json"))

  it "plans zero-member private channels, including ones only the bot is in, and nothing else" do
    commands, _ctx, _fake, out = setup(options: { format: "table" })
    expect(commands.plan).to eq(0)
    expect(out.string).to include("Private channels with zero members (2)", "empty-private", "bot-only-private")
    expect(out.string).not_to include("secret-old (")
  end

  it "needs the admin token to find them and says so" do
    commands, _ctx, _fake, out = setup(:bot_only, options: { format: "table" })
    expect(commands.plan).to eq(2)
    expect(out.string).to include("rule zero_member_private skipped")
  end

  it "can be disabled per rule" do
    fake = FakeSlack.new.install
    ctx = build_context(config_values: { "cleanup" => { "rules" => { "zero_member_private" => { "enabled" => false } } } }, now: fake.now)
    SlackTidy::Cleanup::Scanner.new(ctx).run
    plan = SlackTidy::Cleanup::Planner.new(ctx, exclusions: SlackTidy::Exclusions.new(ctx.config)).build
    expect(plan.candidates).to be_empty
  end

  describe "apply (interactive)" do
    it "never preselects, requires the typed phrase, exports and then deletes" do
      commands, ctx, fake = setup(select: ["C_EMPTYPRIV"], typed: "delete 1 channels", options: { yes: true })
      expect(commands.apply).to eq(0)
      expect(fake.written("admin.conversations.delete").map { |w| w[:params]["channel_id"] }).to eq(["C_EMPTYPRIV"])
      export = JSON.parse(File.read(export_files(ctx).first))
      expect(export["channel"]["id"]).to eq("C_EMPTYPRIV")
      expect(export).to include("members", "messages")
      expect(File.stat(export_files(ctx).first).mode & 0o777).to eq(0o600)
    end

    it "aborts when the typed phrase does not match, even with --yes" do
      commands, _ctx, fake = setup(select: ["C_EMPTYPRIV"], typed: "yes", options: { yes: true })
      expect { commands.apply }.to raise_error(SlackTidy::Aborted)
      expect(fake.written("admin.conversations.delete")).to be_empty
    end

    it "deletes nothing when nothing is selected" do
      commands, _ctx, fake = setup(select: [], typed: "delete 0 channels")
      expect(commands.apply).to eq(0)
      expect(fake.written("admin.conversations.delete")).to be_empty
    end

    it "refuses without a terminal" do
      commands, ctx, = setup
      allow(ctx).to receive(:interactive?).and_return(false)
      expect { commands.apply }.to raise_error(SlackTidy::Aborted, /terminal/)
    end

    it "does not delete channels that are excluded" do
      fake = FakeSlack.new.install
      ctx = build_context(config_values: { "exclusions" => { "names" => ["empty-*"] } }, now: fake.now)
      SlackTidy::Cleanup::Scanner.new(ctx).run
      plan = SlackTidy::Cleanup::Planner.new(ctx, exclusions: SlackTidy::Exclusions.new(ctx.config)).build
      expect(plan.candidates.map { |c| c.channel.id }).to eq(["C_BOTONLYPRIV"])
    end
  end

  describe "apply --from" do
    def csv(content)
      path = File.join(@tmp_dir, "ids.csv")
      File.write(path, content)
      path
    end

    it "deletes only IDs that are current candidates and reports the others" do
      commands, ctx, fake = setup(options: { yes: true })
      ctx.options[:from] = csv("channel_id\nC_EMPTYPRIV\nC_ACTIVE\nC_GEN\n")
      expect(commands.apply).to eq(0)
      expect(fake.written("admin.conversations.delete").map { |w| w[:params]["channel_id"] }).to eq(["C_EMPTYPRIV"])
      expect(log_output).to include("C_ACTIVE: not a candidate, skipped", "C_GEN: not a candidate, skipped")
    end

    it "asks for a plain confirmation without --yes" do
      commands, ctx, fake = setup
      ctx.options[:from] = csv("C_EMPTYPRIV\n")
      allow(ctx.prompt).to receive(:yes?).and_return(false)
      expect { commands.apply }.to raise_error(SlackTidy::Aborted)
      expect(fake.written("admin.conversations.delete")).to be_empty
    end

    it "skips the delete when the export fails, unless --skip-export is given" do
      commands, ctx, fake = setup(options: { yes: true })
      ctx.options[:from] = csv("C_EMPTYPRIV\n")
      allow_any_instance_of(SlackTidy::Cleanup::Exporter).to receive(:export).and_raise(Errno::EACCES) # rubocop:disable RSpec/AnyInstance
      expect(commands.apply).to eq(2)
      expect(fake.written("admin.conversations.delete")).to be_empty
      ctx.options[:skip_export] = true
      commands.apply
      expect(fake.written("admin.conversations.delete").size).to eq(1)
    end

    it "honors --limit" do
      commands, ctx, fake = setup(options: { yes: true, limit: 1 })
      ctx.options[:from] = csv("C_EMPTYPRIV\nC_BOTONLYPRIV\n")
      commands.apply
      expect(fake.written("admin.conversations.delete").size).to eq(1)
    end

    it "makes no writes and no exports in dry-run mode" do
      commands, ctx, fake = setup(options: { yes: true, dry_run: true })
      ctx.options[:from] = csv("C_EMPTYPRIV\n")
      commands.apply
      expect(fake.writes).to be_empty
      expect(export_files(ctx)).to be_empty
    end
  end

  it "refuses to apply without an admin token and explains" do
    commands, = setup(:bot_only, options: { yes: true })
    expect { commands.apply }.to raise_error(SlackTidy::Error, /refuses to run/)
  end
end
