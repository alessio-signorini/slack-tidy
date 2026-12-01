# frozen_string_literal: true

module SlackTidy
  module Archive
    # Builds the shared report hash for `archive plan`.
    module ReportBuilder
      DESCRIPTIONS = {
        ready: "Warned, grace period over, no keep signal.",
        grace: "Warned; waiting for the grace period to end.",
        will_warn: "Stale channels that will be warned by `archive warn`.",
        bot_only: "Only bots posted recently. Suggested, not warned by default.",
        kept: "A human asked to keep the channel, or it is in its keep cooldown.",
        cannot_act: "Missing permission or data. Nothing will be written.",
        excluded: "Excluded by configuration. Never written to."
      }.freeze

      module_function

      def build(context, plan, command: "archive plan")
        buckets = Planner::BUCKETS.map do |id, title|
          rows = plan.bucket(id).map { |e| row(e) }
          { id: id, title: title, description: DESCRIPTIONS[id], rows: rows }
        end
        {
          group: "archive", title: "Archive plan", command: command, generated_at: context.now.iso8601,
          dry_run: context.dry_run?, degraded: plan.degraded, notes: plan.notes, **SlackTidy::Report::Meta.common(context, "archive"),
          capabilities: SlackTidy::CapabilityReport.to_h(context.capabilities)[:capabilities],
          counts: buckets.to_h { |b| [b[:id], b[:rows].size] }.merge(active: plan.active_count),
          buckets: buckets
        }
      end

      def row(entry)
        SlackTidy::Report::Rows.channel_row(entry.channel, entry.activity, reason: entry.reason, bucket: entry.bucket,
                                                                           rule: entry.rule, days_left: entry.days_left,
                                                                           warned_at: entry.warning&.warned_at&.iso8601,
                                                                           archive_after: entry.warning&.archive_after&.iso8601)
      end
    end
  end
end
