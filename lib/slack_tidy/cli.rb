# frozen_string_literal: true

require "thor"
require "json"

module SlackTidy
  module CLI
    # Shared global flags and helpers for the main command and every subcommand group.
    module Common
      def self.included(base)
        base.extend(ClassMethods)
        # Boolean class options deliberately have no default: Thor merges the parent's parsed options
        # under the subcommand's, and a child default would override a flag given to the parent.
        base.class_eval do
          class_option :config, type: :string, desc: "Config file (default ./slack-tidy.yml, then $SLACK_TIDY_CONFIG)"
          class_option :dry_run, type: :boolean, desc: "No writes to Slack; print what would happen"
          class_option :yes, type: :boolean, desc: "Skip interactive confirmations"
          class_option :json, type: :boolean, desc: "Machine-readable output on stdout"
          class_option :post_summary, type: :string, banner: "CHANNEL", desc: "Post a short summary to this channel"
          class_option :max_age, type: :string, banner: "DURATION", desc: "Max age of cached scans (default 24h)"
          class_option :refresh, type: :boolean, desc: "Force a rescan"
          class_option :auto, type: :boolean, desc: "Auto-run prerequisite steps (--no-auto to disable)"
          class_option :limit, type: :numeric, banner: "N", desc: "Max write actions this run"
          class_option :only, type: :string, banner: "PATTERN", desc: "Only channels matching this glob"
          class_option :exclude, type: :string, banner: "PATTERN", desc: "Skip channels matching this glob"
          class_option :verbose, type: :boolean, desc: "Debug logging and stack traces"
          class_option :quiet, type: :boolean, desc: "Errors only"
          class_option :color, type: :boolean, desc: "Colored output (--no-color for plain)"
        end
      end

      module ClassMethods
        def exit_on_failure?
          true
        end

        # Compact help for subcommand groups: "scan" instead of "slack-tidy archive scan" on
        # every line. Main overrides this with its own two-section layout. The positional
        # boolean matches Thor's signature.
        def help(shell, subcommand = false) # rubocop:disable Style/OptionalBooleanParameter
          list = printable_commands(true, subcommand)
          sort_commands!(list)
          rest = list.map { |usage, _| usage.delete_prefix("#{basename} ").split(" ", 2) }
          group = rest.map(&:first).uniq
          compact = group.size == 1 && rest.all? { |tokens| tokens.size == 2 }
          list.each_with_index { |row, i| row[0] = compact ? rest[i][1] : rest[i].join(" ") }
          shell.say "Usage: #{basename} #{group.first} SUBCOMMAND [OPTIONS]" if compact
          shell.say
          shell.say "Subcommands:"
          shell.print_table(list, indent: 2, truncate: true)
          shell.say
          class_options_help(shell)
        end

        def examples(*commands)
          "Examples:\n#{commands.map { |c| "\x5  #{c}" }.join("\n")}"
        end

        # Plan commands share the report flags.
        def plan_options
          method_option :format, type: :string, default: "all", enum: %w[table json html all],
                                 desc: "Output format"
          method_option :output, type: :string, banner: "PATH", desc: "HTML report path"
          method_option :open, type: :boolean, desc: "Open the HTML report"
        end
      end

      private

      def context
        @context ||= build_context
      end

      def build_context
        cli = {}
        cli["limit"] = options[:limit].to_i if options[:limit]
        cli["max_age"] = options[:max_age] if options[:max_age]
        config = Config.load(path: options[:config], cli: cli)
        logger = Logger.new(level: log_level, color: options[:color] == false || ENV.key?("NO_COLOR") ? false : nil)
        Context.new(config: config, logger: logger, options: options.to_h.transform_keys(&:to_sym))
      end

      def log_level
        return :debug if options[:verbose]

        options[:quiet] ? :quiet : :info
      end

      # Exit codes other than 0 are raised as SystemExit so Thor does not print help.
      def finish(code)
        exit(code) unless code.nil? || code.zero?
      end

      def not_implemented(name)
        context.logger.error("#{name} is not implemented yet.")
        exit(EXIT_ERROR)
      end

      def not_enabled(name)
        context.logger.info("#{name}: not enabled in this version")
        exit(EXIT_OK)
      end
    end
  end
end

require_relative "cli/archive"
require_relative "cli/merge"
require_relative "cli/cleanup"
require_relative "cli/cache"
require_relative "cli/doctor"

module SlackTidy
  module CLI
    class Main < Thor
      include Common

      desc "doctor", "Check connectivity, proxy, tokens, scopes and LLM; print the capability matrix"
      long_desc examples("slack-tidy doctor", "slack-tidy doctor --json")
      def doctor
        finish(Doctor.new(context).call)
      end

      desc "archive SUBCOMMAND", "Find and archive stale channels"
      subcommand "archive", Archive

      desc "merge SUBCOMMAND", "Suggest channel merges"
      subcommand "merge", Merge

      desc "cleanup SUBCOMMAND", "Find channels that should be deleted"
      subcommand "cleanup", Cleanup

      desc "cache SUBCOMMAND", "Inspect or wipe the local cache"
      subcommand "cache", Cache

      desc "help [COMMAND] [SUBCOMMAND]", "Describe available commands or one specific command (with examples)"
      def help(command = nil, subcommand = nil)
        group = { "archive" => Archive, "merge" => Merge, "cleanup" => Cleanup, "cache" => Cache }[command]
        return group.start(["help", subcommand]) if group && subcommand

        super(command)
      end

      desc "version", "Print the version"
      def version
        puts "slack-tidy #{VERSION}"
      end

      def self.exit_on_failure?
        true
      end

      # Splits the top-level help into command groups and standalone commands. The positional
      # boolean matches Thor's signature.
      def self.help(shell, subcommand = false) # rubocop:disable Style/OptionalBooleanParameter
        list = printable_commands(true, subcommand)
        sort_commands!(list)
        list.each { |row| row[0] = row[0].delete_prefix("#{basename} ") }
        groups, singles = list.partition { |usage, _| usage.include?(" SUBCOMMAND") }
        shell.say "Usage: #{basename} COMMAND [SUBCOMMAND] [OPTIONS]"
        shell.say
        shell.say "Command groups:"
        shell.print_table(groups, indent: 2, truncate: true)
        shell.say
        shell.say "Commands:"
        shell.print_table(singles, indent: 2, truncate: true)
        shell.say
        class_options_help(shell)
      end
    end

    # Entry point used by exe/slack-tidy. Maps errors to one line plus a hint and the documented exit codes.
    def self.run(argv)
      Main.start(argv)
    rescue Error => e
      report_error(e, argv)
      exit(e.exit_code)
    rescue Interrupt
      warn("Aborted.")
      exit(EXIT_ABORTED)
    end

    def self.report_error(error, argv)
      warn(Redactor.text("✗ #{error.message}"))
      warn("  Hint: #{error.hint}") if error.hint
      warn(error.backtrace.join("\n")) if argv.include?("--verbose")
    end
  end
end
