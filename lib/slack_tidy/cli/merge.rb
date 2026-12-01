# frozen_string_literal: true

module SlackTidy
  module CLI
    class Merge < Thor
      include Common

      desc "scan", "Inventory channels, members and message samples into the cache"
      long_desc examples("slack-tidy merge scan", "slack-tidy merge scan --refresh")
      def scan
        finish(SlackTidy::Merge::Commands.new(context).scan)
      end

      desc "plan", "Suggest channel merges (auto-scans and runs the LLM analysis if stale)"
      long_desc examples("slack-tidy merge plan", "slack-tidy merge plan --format html --open")
      plan_options
      def plan
        finish(SlackTidy::Merge::Commands.new(context).plan)
      end

      desc "warn", "Not enabled in this version"
      def warn
        not_enabled("merge warn")
      end

      desc "apply", "Not enabled in this version"
      def apply
        not_enabled("merge apply")
      end
    end
  end
end
