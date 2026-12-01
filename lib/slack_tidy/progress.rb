# frozen_string_literal: true

require "tty-progressbar"

module SlackTidy
  # Progress bar on stderr when it is a terminal; silent otherwise.
  class Progress
    NULL = Struct.new(:dummy) do
      def advance(*) = nil
      def finish = nil
    end.new

    def self.build(context, total:, title:)
      return NULL unless $stderr.tty? && !context.json? && context.logger.level != :quiet && total.positive?

      new(TTY::ProgressBar.new("#{title} [:bar] :current/:total", total: total, output: $stderr, width: 30))
    end

    def initialize(bar)
      @bar = bar
    end

    def advance(step = 1) = @bar.advance(step)
    def finish = @bar.finish
  end
end
