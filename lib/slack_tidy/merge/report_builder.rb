# frozen_string_literal: true

module SlackTidy
  module Merge
    # Builds the report hash for `merge plan` (terminal, JSON and HTML all read this).
    module ReportBuilder
      module_function

      def build(context, plan, command: "merge plan")
        clusters = plan.clusters.each_with_index.map { |r, i| cluster_hash(r, i + 1, plan) }
        {
          group: "merge", title: "Merge plan", command: command, generated_at: context.now.iso8601, dry_run: context.dry_run?,
          degraded: plan.degraded?, notes: plan.notes, **SlackTidy::Report::Meta.common(context, "merge"),
          banner: plan.heuristic_only ? "Heuristic only: no LLM configured" : nil,
          llm: llm_hash(plan), capabilities: SlackTidy::CapabilityReport.to_h(context.capabilities)[:capabilities],
          counts: { clusters: clusters.size, misused: plan.misused.size }, clusters: clusters,
          misused: plan.misused.map { |c| misused_row(c, plan) }, buckets: []
        }
      end

      def llm_hash(plan)
        { provider: plan.llm_info[:provider], models: plan.llm_info[:models],
          usage: { input_tokens: plan.usage.input_tokens, output_tokens: plan.usage.output_tokens, calls: plan.usage.calls } }
      end

      def cluster_hash(result, number, plan)
        ids = result.cluster.ids
        judge = result.failed? ? nil : result.judge
        tag_counts = ids.flat_map { |id| plan.profiles.dig(id, "tags") || [] }.tally
        shared = tag_counts.select { |_, n| n > 1 }.keys
        {
          id: number, channel_ids: ids, recommendation: judge&.fetch("recommendation"), target_channel_id: judge&.fetch("target_channel_id"),
          proposed_name: judge&.fetch("proposed_name"), sources: judge&.fetch("sources"), reason: judge&.fetch("reason"),
          confidence: judge&.fetch("confidence"), llm_failed: result.failed?, llm_error: result.failed? ? result.judge["error"] : nil,
          score: result.cluster.pairs.map(&:score).max.round(3), shared_tags: shared,
          channels: ids.map { |id| channel_row(plan.channels[id], plan, shared) },
          pairs: result.cluster.pairs.map { |p| pair_hash(p) }, overlap: overlap(ids, plan)
        }
      end

      def channel_row(channel, plan, shared)
        profile = plan.profiles[channel.id]
        sample = plan.samples[channel.id]
        SlackTidy::Report::Rows.channel_row(channel, plan.activities[channel.id],
                                            summary: profile&.dig("summary"), tags: profile&.dig("tags") || [], shared_tags: (profile&.dig("tags") || []) & shared,
                                            audience: profile&.dig("audience"), low_evidence: profile ? profile["low_evidence"] : true,
                                            weekly: sample&.dig(:weekly) || [], members_known: plan.member_sets.key?(channel.id))
      end

      def pair_hash(pair)
        { a: pair.a, b: pair.b, score: pair.score.round(3), metrics: pair.metrics.transform_values { |v| v&.round(3) } }
      end

      # Intersection sizes between the member lists, when all are known.
      def overlap(ids, plan)
        sets = ids.to_h { |id| [id, plan.member_sets[id]&.to_set] }
        known = sets.values.none?(&:nil?)
        sizes = ids.map { |id| sets[id]&.size || plan.channels[id].member_count }
        matrix = known ? ids.map { |a| ids.map { |b| (sets[a] & sets[b]).size } } : nil
        { channel_ids: ids, sizes: sizes, known: known, matrix: matrix }
      end

      def misused_row(channel, plan)
        profile = plan.profiles[channel.id]
        suggestion = plan.clusters.find { |r| r.cluster.ids.include?(channel.id) && r.judge && r.judge["proposed_name"] }&.judge&.fetch("proposed_name")
        SlackTidy::Report::Rows.channel_row(channel, plan.activities[channel.id], misuse_note: profile["misuse_note"],
                                                                                  suggested_name: suggestion, summary: profile["summary"])
      end
    end
  end
end
