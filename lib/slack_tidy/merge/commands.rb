# frozen_string_literal: true

module SlackTidy
  module Merge
    class Commands
      include CommandSupport

      def initialize(context)
        @ctx = context
      end

      def scan
        header(%i[bot admin discovery])
        ensure_archive_scan
        result = Scanner.new(@ctx, exclusions: exclusions).run(force: @ctx.options[:refresh])
        @ctx.logger.success("Scanned #{result.channels.size} eligible channels.")
        @ctx.logger.warn("Members unknown for #{result.members_unknown} channels (counts only).") if result.members_unknown.positive?
        @ctx.logger.warn("No readable messages for #{result.no_sample} channels (profiled from name, topic and purpose).") if result.no_sample.positive?
        exit_code_for(@ctx.capabilities.degraded?(%i[bot admin discovery]) || result.notes.any?)
      end

      def plan
        header(Capabilities::MERGE_CAPS)
        ensure_archive_scan
        ensure_scan(Scanner::SCAN) { Scanner.new(@ctx, exclusions: exclusions).run }
        plan = Planner.new(@ctx, exclusions: exclusions).build
        report = ReportBuilder.build(@ctx, plan)
        path = emit_report(report)
        print_usage(plan)
        post_summary("merge plan", counts: { "clusters" => report[:clusters].size, "misused channels" => report[:misused].size },
                                   names: { "clusters" => report[:clusters].map { |c| c[:channels].map { |ch| ch[:name] }.join(" + ") } }, report_path: path)
        exit_code_for(plan.degraded?)
      end

      private

      def ensure_archive_scan
        ensure_scan(Archive::Scanner::SCAN) { Archive::Scanner.new(@ctx).run }
      end

      def print_usage(plan)
        return if plan.heuristic_only || @ctx.json?

        usage = plan.usage
        @ctx.out.puts("LLM usage: #{usage.calls} calls, #{usage.input_tokens} input / #{usage.output_tokens} output tokens (#{plan.llm_info[:provider]}).")
      end
    end
  end
end
