# frozen_string_literal: true

module SlackTidy
  module Cleanup
    Candidate = Struct.new(:channel, :rule_id, :reason, :evidence, keyword_init: true)
    Snapshot = Struct.new(:channels, :activities, keyword_init: true)

    # Adding a rule = one class in cleanup/rules/ + one entry here + one config key (docs/development.md).
    module Rules
      module_function

      def all
        [ZeroMemberPrivate.new]
      end

      def enabled(config)
        all.reject { |rule| config.dig("cleanup", "rules", rule.id, "enabled") == false }
      end
    end
  end
end
