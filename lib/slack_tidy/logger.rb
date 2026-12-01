# frozen_string_literal: true

require "pastel"

module SlackTidy
  # Human logs go to stderr so that --json output on stdout stays clean.
  class Logger
    LEVELS = { debug: 0, info: 1, warn: 2, error: 3, quiet: 4 }.freeze

    attr_reader :level

    def initialize(io: $stderr, level: :info, color: nil)
      @io = io
      @level = level
      color = io.respond_to?(:tty?) && io.tty? && !ENV.key?("NO_COLOR") if color.nil?
      @pastel = Pastel.new(enabled: color)
    end

    def level=(value)
      raise ArgumentError, "unknown level #{value}" unless LEVELS.key?(value)

      @level = value
    end

    def debug(message) = log(:debug, message, :dim)
    def info(message) = log(:info, message)
    def warn(message) = log(:warn, "⚠ #{message}", :yellow)
    def error(message) = log(:error, "✗ #{message}", :red)
    def success(message) = log(:info, "✓ #{message}", :green)

    def debug?
      LEVELS[@level] <= LEVELS[:debug]
    end

    private

    def log(severity, message, style = nil)
      return if LEVELS[severity] < LEVELS[@level]

      text = Redactor.text(message)
      text = @pastel.public_send(style, text) if style
      @io.puts(text)
    end
  end
end
