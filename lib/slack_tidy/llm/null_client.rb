# frozen_string_literal: true

module SlackTidy
  module LLM
    # Used when no provider is configured. Callers check #null? and use heuristic-only analysis.
    class NullClient < Client
      def null? = true
      def provider = "none"

      def complete_json(**)
        raise Unavailable, "No LLM is configured."
      end
    end
  end
end
