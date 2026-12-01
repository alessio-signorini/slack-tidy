# frozen_string_literal: true

require "securerandom"
require "pastel"
require "json"
require "tty-prompt"

module SlackTidy
  # Everything a command needs for one run: config, logger, flags, audit log, lazily opened cache.
  class Context
    attr_reader :config, :logger, :options, :run_id, :env, :pastel

    def initialize(config:, logger:, options: {}, env: ENV, run_id: SecureRandom.uuid)
      @config = config
      @logger = logger
      @options = options
      @env = env
      @run_id = run_id
      @pastel = Pastel.new(enabled: options[:color] != false && !env.key?("NO_COLOR") && $stdout.tty?)
    end

    def dry_run? = options[:dry_run] ? true : false
    def json? = options[:json] ? true : false
    def yes? = options[:yes] ? true : false

    def cache
      @cache ||= Cache.new(config.data_dir)
    end

    def store
      @store ||= Store.new(cache, now: -> { now })
    end

    def audit
      @audit ||= AuditLog.new(path: File.join(config.data_dir, "audit.jsonl"), run_id: run_id, dry_run: dry_run?)
    end

    def http(base_url, **)
      HTTP.connection(base_url, env: env, logger: logger, dry_run: dry_run?, config: config, **)
    end

    def now
      @now ||= Time.now.utc
    end

    def client
      @client ||= Slack::Client.new(env: env, config: config, logger: logger, dry_run: dry_run?)
    end

    # Probed once per run.
    def capabilities
      @capabilities ||= Capabilities.probe(client, llm: llm_status, now: now)
    end

    def llm_status
      LLM.status(env, config)
    end

    def llm
      @llm ||= LLM.build(env: env, config: config, logger: logger)
    end

    def interactive?
      $stdin.tty?
    end

    def prompt
      @prompt ||= TTY::Prompt.new(output: out)
    end

    # plan -> confirm -> apply. --yes and --dry-run skip the question.
    def confirm(question)
      return true if yes? || dry_run?

      raise Aborted.new("Confirmation required but input is not interactive.", hint: "Pass --yes to run non-interactively.") unless $stdin.tty?
      return true if prompt.yes?(question, default: false)

      raise Aborted, "Aborted by user."
    end

    # Human-facing output goes to stdout, or to stderr when --json owns stdout.
    def out
      json? ? $stderr : $stdout
    end

    # Machine-readable output goes to stdout; human text is logged to stderr.
    def emit_json(data)
      $stdout.puts(JSON.pretty_generate(data))
    end
  end
end
