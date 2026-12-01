# frozen_string_literal: true

require "json"

module SlackTidy
  module Cleanup
    Plan = Struct.new(:candidates, :excluded, :skipped_rules, :notes, :degraded, keyword_init: true) do
      def degraded? = degraded ? true : false
    end

    class Planner
      def initialize(context, exclusions:)
        @ctx = context
        @exclusions = exclusions
      end

      def build
        caps = @ctx.capabilities
        channels = @ctx.store.channels.select { |c| @exclusions.included?(c) }
        excluded, eligible = channels.partition { |c| @exclusions.excluded?(c) }
        snapshot = Snapshot.new(channels: eligible, activities: @ctx.store.activities)
        runnable, skipped = Rules.enabled(@ctx.config).partition { |r| r.required_capabilities.all? { |c| caps.available?(c) } }
        notes = JSON.parse(@ctx.cache.meta("scan.#{Scanner::SCAN}.notes") || "[]")
        candidates = runnable.flat_map { |rule| rule.candidates(snapshot) }
        Plan.new(candidates: candidates.sort_by { |c| c.channel.name }, skipped_rules: skipped,
                 excluded: excluded.map { |c| [c, @exclusions.reason(c)] }, notes: notes,
                 degraded: caps.degraded?(Capabilities::CLEANUP_CAPS) || skipped.any? || notes.any?)
      end
    end

    module ReportBuilder
      module_function

      def build(context, plan, command: "cleanup plan")
        activities = context.store.activities
        buckets = Rules.enabled(context.config).map do |rule|
          rows = plan.candidates.select { |c| c.rule_id == rule.id }.map { |c| row(c, activities) }
          { id: rule.id, title: rule.description, description: "Candidates for deletion after human review.", rows: rows }
        end
        buckets << { id: "excluded", title: "Excluded", description: "Excluded by configuration. Never touched.",
                     rows: plan.excluded.map { |ch, why| SlackTidy::Report::Rows.channel_row(ch, activities[ch.id], reason: why) } }
        notes = plan.notes + plan.skipped_rules.map { |r| "rule #{r.id} skipped: needs #{r.required_capabilities.join(', ')} token" }
        { group: "cleanup", title: "Cleanup plan", command: command, generated_at: context.now.iso8601, dry_run: context.dry_run?,
          degraded: plan.degraded?, notes: notes, **SlackTidy::Report::Meta.common(context, "cleanup"),
          capabilities: SlackTidy::CapabilityReport.to_h(context.capabilities)[:capabilities],
          counts: buckets.to_h { |b| [b[:id], b[:rows].size] }, buckets: buckets }
      end

      def row(candidate, activities)
        SlackTidy::Report::Rows.channel_row(candidate.channel, activities[candidate.channel.id],
                                            reason: candidate.reason, rule: candidate.rule_id, evidence: candidate.evidence)
      end
    end
  end
end
