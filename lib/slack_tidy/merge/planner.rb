# frozen_string_literal: true

module SlackTidy
  module Merge
    ClusterResult = Struct.new(:cluster, :judge, keyword_init: true) do
      def failed? = judge && judge["llm_failed"] ? true : false
    end

    Plan = Struct.new(:clusters, :misused, :heuristic_only, :channels, :profiles, :member_sets, :activities, :samples, :notes,
                      :degraded, :llm_info, :usage, keyword_init: true) do
      def degraded? = degraded ? true : false
    end

    # `merge plan`: profile, pair, cluster, judge. Falls back to heuristics when no LLM is configured.
    class Planner
      def initialize(context, exclusions:)
        @ctx = context
        @exclusions = exclusions
        @llm = context.llm
      end

      def build
        channels, archive_plan = Merge.eligible_channels(@ctx, @exclusions)
        by_id = channels.to_h { |c| [c.id, c] }
        members = @ctx.store.members.slice(*by_id.keys)
        profiles = @llm.null? ? {} : profile_channels(channels)
        pairs = Pairing.new(@ctx.config, channels: channels, members: members, tags: tags_of(profiles), use_tags: !@llm.null?).pairs
        clusters = Clustering.build(pairs, @ctx.config["merge.max_cluster_size"])
        results = judge(clusters, by_id, profiles)
        activities = @ctx.store.activities
        assemble(results, by_id, profiles, members, activities, archive_plan.notes, channels)
      end

      private

      def profile_channels(channels)
        limited = channels.sort_by { |c| -c.member_count.to_i }.first(@ctx.config["llm.max_channels_per_run"])
        profiler = Profiler.new(@ctx, @llm)
        prepared = profiler.prepare(limited, Sampler.new(@ctx))
        estimate = profiler.estimate_tokens(prepared.jobs) + ([limited.size / 10, 1].max * 1500)
        @ctx.logger.info("LLM analysis: #{prepared.jobs.size} channels to profile (#{prepared.cached.size} cached), ~#{estimate} tokens estimated.")
        @ctx.confirm("Estimated #{estimate} tokens exceeds llm.confirm_above_tokens. Continue?") if estimate > @ctx.config["llm.confirm_above_tokens"]
        prepared.cached.merge(profiler.run(prepared.jobs))
      end

      def tags_of(profiles)
        profiles.reject { |_, p| p["llm_failed"] }.transform_values { |p| p["tags"] }
      end

      def judge(clusters, by_id, profiles)
        return clusters.map { |c| ClusterResult.new(cluster: c) } if @llm.null?

        judge = Judge.new(@ctx, @llm)
        activities = @ctx.store.activities
        prompts = clusters.map { |c| judge.prompt(c, by_id, profiles, activities) }
        decisions = judge.judge_all(clusters, prompts)
        clusters.zip(decisions).map { |c, d| ClusterResult.new(cluster: c, judge: d) }
      end

      def assemble(results, by_id, profiles, members, activities, notes, channels)
        sorted = results.sort_by { |r| [-(confidence(r) || 0), -r.cluster.ids.sum { |id| by_id[id].member_count.to_i }] }
        misused = profiles.select { |_, p| p["name_fits_content"] == false }.keys.filter_map { |id| by_id[id] }
        samples = @ctx.store.merge_samples
        notes += ["member overlap uses counts only for #{channels.count { |c| !members.key?(c.id) }} channels"] if channels.any? { |c| !members.key?(c.id) }
        Plan.new(clusters: sorted, misused: misused, heuristic_only: @llm.null?, channels: by_id, profiles: profiles, member_sets: members,
                 activities: activities, samples: samples, notes: notes, degraded: @llm.null? || notes.any?,
                 llm_info: { provider: @llm.provider, models: @llm.models }, usage: @llm.usage)
      end

      def confidence(result)
        result.judge && !result.failed? ? result.judge["confidence"] : result.cluster.pairs.map(&:score).max
      end
    end
  end
end
