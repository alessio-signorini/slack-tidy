# frozen_string_literal: true

module SlackTidy
  EXIT_OK = 0
  EXIT_ERROR = 1
  EXIT_DEGRADED = 2
  EXIT_CONFIG = 3
  EXIT_ABORTED = 4

  class Error < StandardError
    attr_reader :hint

    def initialize(message = nil, hint: nil)
      super(message)
      @hint = hint
    end

    def exit_code
      EXIT_ERROR
    end
  end

  class ConfigError < Error
    def exit_code
      EXIT_CONFIG
    end
  end

  class Aborted < Error
    def exit_code
      EXIT_ABORTED
    end
  end

  # Raised when a write is attempted while --dry-run is active.
  class DryRunViolation < Error; end
end
