# frozen_string_literal: true

module SlackTidy
  # Helpers shared by the archive, merge and cleanup command objects.
  module CommandSupport
    private

    def header(names)
      return if @ctx.json? || @ctx.logger.level == :quiet

      CapabilityReport.header(@ctx.capabilities, names, @ctx.pastel).each { |line| @ctx.out.puts(line) }
      @ctx.out.puts
    end

    def exclusions(extra: {})
      Exclusions.new(@ctx.config, only: @ctx.options[:only], exclude: @ctx.options[:exclude], **extra)
    end

    # Runs a prerequisite scan when the cached one is missing or older than --max-age.
    def ensure_scan(name, force: false) # rubocop:disable Naming/PredicateMethod
      force ||= @ctx.options[:refresh]
      return false if !force && @ctx.store.scan_fresh?(name, @ctx.config.max_age_seconds)

      if @ctx.options[:auto] == false && !force
        raise Error.new("No fresh #{name} scan in the cache.", hint: "Run `slack-tidy #{name} scan` first, or drop --no-auto.")
      end

      yield
      true
    end

    # Returns the path of the HTML report if one was written.
    def emit_report(report)
      Report::Output.new(@ctx, @ctx.options).emit(report)
    end

    # --post-summary: a short Block Kit message after the command. Goes through the safety gate like any write.
    def post_summary(command, counts:, names: {}, gate: nil, report_path: nil)
      target = @ctx.options[:post_summary]
      return unless target

      gate ||= SafetyGate.new(@ctx, exclusions: exclusions, limit: nil)
      Summary.new(@ctx, gate).post(target, command: command, counts: counts, names: names, report_path: report_path)
    end

    def exit_code_for(degraded)
      degraded ? EXIT_DEGRADED : EXIT_OK
    end

    def write_limit
      @ctx.config.write_limit
    end
  end
end
