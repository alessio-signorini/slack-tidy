# frozen_string_literal: true

module SlackTidy
  module CLI
    class Cleanup < Thor
      include Common

      desc "scan", "Find deletion candidates (v1 rule: zero-member private channels)"
      long_desc examples("slack-tidy cleanup scan")
      def scan
        finish(SlackTidy::Cleanup::Commands.new(context).scan)
      end

      desc "plan", "Show deletion candidates"
      long_desc examples("slack-tidy cleanup plan", "slack-tidy cleanup plan --format html --open")
      plan_options
      def plan
        finish(SlackTidy::Cleanup::Commands.new(context).plan)
      end

      desc "apply", "Select candidates, confirm by typing, export, then delete"
      long_desc examples("slack-tidy cleanup apply", "slack-tidy cleanup apply --from ids.csv --export-dir ./exports")
      method_option :from, type: :string, banner: "FILE.csv", desc: "Channel IDs to delete (non-interactive)"
      method_option :export_dir, type: :string, banner: "PATH", desc: "Where to write exports (default ./exports)"
      method_option :skip_export, type: :boolean, default: false, desc: "Delete even if the export fails"
      def apply
        finish(SlackTidy::Cleanup::Commands.new(context).apply)
      end
    end
  end
end
