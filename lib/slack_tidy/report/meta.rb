# frozen_string_literal: true

module SlackTidy
  module Report
    # Header data shared by every report: workspace, config summary and LLM provider.
    module Meta
      SUMMARY_KEYS = {
        "archive" => %w[archive.inactive_days archive.human_inactive_days archive.grace_days archive.keep_cooldown_days
                        archive.min_channel_age_days archive.max_actions_per_run],
        "cleanup" => %w[cleanup.rules.zero_member_private.enabled],
        "merge" => %w[merge.sample_messages merge.sample_days merge.pair_threshold merge.max_cluster_size]
      }.freeze

      module_function

      def common(context, group)
        llm = context.llm_status[:detail]
        {
          team_id: context.capabilities.team_id, team_name: context.capabilities.team_name,
          config_summary: SUMMARY_KEYS.fetch(group).to_h { |key| [key, context.config[key]] },
          llm_provider: llm && { provider: llm[:provider], models: llm[:models] }
        }
      end
    end
  end
end
