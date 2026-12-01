# frozen_string_literal: true

require "tmpdir"
require "fileutils"

# Builds a Context wired to a temp data dir and a captured logger.
module Helpers
  def build_context(profile: :full, options: {}, env: {}, config_values: {}, now: Time.now.utc)
    @tmp_dir = Dir.mktmpdir
    @log_io = StringIO.new
    full_env = FakeSlack.env(profile).merge("SLACK_TIDY_DATA_DIR" => @tmp_dir).merge(env)
    cli = { "data_dir" => @tmp_dir }.merge(config_values)
    cli["limit"] = options[:limit] if options[:limit]
    config = SlackTidy::Config.load(env: full_env, cli: cli)
    logger = SlackTidy::Logger.new(io: @log_io, level: :debug, color: false)
    ctx = SlackTidy::Context.new(config: config, logger: logger, options: options, env: full_env)
    ctx.instance_variable_set(:@now, now)
    ctx
  end

  def log_output = @log_io.string

  def cleanup_tmp
    FileUtils.remove_entry(@tmp_dir) if @tmp_dir && File.exist?(@tmp_dir)
  end
end

RSpec::Matchers.define_negated_matcher :not_include, :include

# Collects the choices a tty-prompt multi_select block declares.
MenuStub = Struct.new(:choices) do
  def choice(label, value) = choices << [label, value]
end
