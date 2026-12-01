# frozen_string_literal: true

require "json"

module SlackTidy
  module Report
    module JsonRenderer
      module_function

      def render(report)
        JSON.pretty_generate(report)
      end
    end
  end
end
