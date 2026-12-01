# frozen_string_literal: true

module SlackTidy
  module CLI
    class Archive < Thor
      include Common

      desc "scan", "Inventory channels and their activity into the cache"
      long_desc examples("slack-tidy archive scan", "slack-tidy archive scan --refresh --only 'proj-*'")
      def scan
        finish(SlackTidy::Archive::Commands.new(context).scan)
      end

      desc "plan", "Show what would be warned and archived (auto-scans if stale)"
      long_desc examples("slack-tidy archive plan --dry-run", "slack-tidy archive plan --format json --json",
                         "slack-tidy archive plan --format html --output reports/archive.html --open")
      plan_options
      method_option :include_bot_only, type: :boolean, desc: "Treat bot-only channels as warn candidates"
      def plan
        finish(SlackTidy::Archive::Commands.new(context).plan)
      end

      desc "warn", "Post warning messages to stale channels"
      long_desc examples("slack-tidy archive warn --dry-run", "slack-tidy archive warn --limit 10 --yes")
      method_option :include_bot_only, type: :boolean, desc: "Also warn bot-only channels"
      def warn
        finish(SlackTidy::Archive::Commands.new(context).warn)
      end

      desc "apply", "Archive warned channels past the grace period with no keep signal"
      long_desc examples("slack-tidy archive apply --dry-run",
                         "slack-tidy archive apply --yes --post-summary ops-notifications")
      def apply
        finish(SlackTidy::Archive::Commands.new(context).apply)
      end
    end
  end
end
