# frozen_string_literal: true

require "tty-table"

module SlackTidy
  module Cleanup
    class Commands
      include CommandSupport

      def initialize(context)
        @ctx = context
      end

      def scan
        header(Capabilities::CLEANUP_CAPS)
        inventory = Scanner.new(@ctx).run
        @ctx.logger.success("Scanned #{inventory.channels.size} channels (#{inventory.source}).")
        plan = build_plan
        @ctx.logger.info("#{plan.candidates.size} deletion candidates.")
        exit_code_for(plan.degraded?)
      end

      def plan
        header(Capabilities::CLEANUP_CAPS)
        ensure_scan(Scanner::SCAN) { Scanner.new(@ctx).run }
        plan = build_plan
        report = Cleanup::ReportBuilder.build(@ctx, plan)
        path = emit_report(report)
        post_summary("cleanup plan", counts: report[:buckets].to_h { |b| [b[:title], b[:rows].size] },
                                     names: { "candidates" => plan.candidates.map { |c| c.channel.name } }, report_path: path)
        exit_code_for(plan.degraded?)
      end

      def apply
        header(Capabilities::CLEANUP_CAPS)
        require_delete_capability!
        ensure_scan(Scanner::SCAN) { Scanner.new(@ctx).run }
        plan = build_plan
        selected = select_candidates(plan)
        return finish_empty(plan) if selected.empty?

        gate = SafetyGate.new(@ctx, exclusions: exclusions, limit: write_limit)
        results = delete_all(gate, selected.first(write_limit))
        summarize_apply(results, gate)
        exit_code_for(plan.degraded? || results.any? { |r| r.outcome.failed? || r.outcome.skipped? })
      end

      private

      def build_plan
        Planner.new(@ctx, exclusions: exclusions).build
      end

      def require_delete_capability!
        caps = @ctx.capabilities
        return if caps.available?(:admin) && caps.scope?(:admin, "admin.conversations:write")

        raise Error.new("cleanup apply refuses to run: deleting channels needs the admin token with admin.conversations:write.",
                        hint: "Set SLACK_ADMIN_TOKEN (see docs/permissions.md). `cleanup plan` still works without it.")
      end

      def select_candidates(plan)
        @ctx.options[:from] ? select_from_file(plan) : select_interactively(plan)
      end

      def select_from_file(plan)
        ids = read_ids(@ctx.options[:from])
        by_id = plan.candidates.to_h { |c| [c.channel.id, c] }
        (ids - by_id.keys).each { |id| @ctx.logger.warn("#{id}: not a candidate, skipped") }
        selected = by_id.values_at(*ids).compact.uniq
        return selected if selected.empty?

        show(selected)
        @ctx.confirm("Delete #{selected.size} channels?")
        selected
      end

      def read_ids(path)
        raise ConfigError.new("File not found: #{path}", hint: "Pass a CSV with channel IDs (first column or a channel_id column).") unless File.exist?(path)

        rows = File.readlines(path, chomp: true).map { |l| l.split(",").map { |c| c.strip.delete('"') } }.reject { |r| r.empty? || r.first.empty? }
        column = rows.first.index { |c| c.casecmp?("channel_id") || c.casecmp?("id") }
        rows.shift if column
        rows.map { |r| r[column || 0] }.compact.uniq
      end

      def select_interactively(plan)
        return [] if plan.candidates.empty?

        show(plan.candidates)
        return plan.candidates if @ctx.dry_run?

        raise Aborted.new("Interactive selection needs a terminal.", hint: "Use --from FILE.csv for non-interactive runs.") unless @ctx.interactive?

        selected = @ctx.prompt.multi_select("Select channels to DELETE (space to toggle, enter to confirm):", per_page: 15) do |menu|
          plan.candidates.each { |c| menu.choice(label(c), c) }
        end
        return [] if selected.empty?

        confirm_typed(selected)
        selected
      end

      # --yes deliberately does not skip this.
      def confirm_typed(selected)
        phrase = "delete #{selected.size} channels"
        show(selected)
        answer = @ctx.prompt.ask("Type '#{phrase}' to confirm:")
        raise Aborted, "Aborted: confirmation did not match." unless answer.to_s.strip == phrase
      end

      def label(candidate)
        ch = candidate.channel
        activity = @ctx.store.activities[ch.id]
        "##{ch.name} (#{ch.id}) created #{Ts.date(ch.created) || '?'}, last activity #{Ts.date(activity&.last_message_ts) || '?'} - #{candidate.reason}"
      end

      def show(candidates)
        @ctx.out.puts(@ctx.pastel.yellow("DRY RUN: no changes will be made.")) if @ctx.dry_run?
        rows = candidates.map { |c| [c.channel.name, c.channel.id, Ts.date(c.channel.created) || "-", c.reason] }
        @ctx.out.puts(TTY::Table.new(header: %w[Channel ID Created Reason], rows: rows).render(:basic, padding: [0, 1], resize: false, width: 400))
      end

      def delete_all(gate, selected)
        dir = @ctx.options[:export_dir] || @ctx.config.exports_dir
        applier = Applier.new(@ctx, gate, export_dir: dir, skip_export: @ctx.options[:skip_export])
        results = selected.map { |c| applier.delete(c) }
        results.each { |r| @ctx.out.puts(result_line(r)) }
        results
      end

      def result_line(result)
        name = "##{result.candidate.channel.name}"
        outcome = result.outcome
        if outcome.done? then @ctx.pastel.green("✓ deleted #{name}") + (result.note ? " (#{result.note})" : "")
        elsif outcome.dry_run? then "• would export and delete #{name}"
        else @ctx.pastel.yellow("⚠ #{name} not deleted: #{outcome.reason || result.note}")
        end
      end

      def finish_empty(plan)
        @ctx.logger.info("Nothing to delete.")
        exit_code_for(plan.degraded?)
      end

      def summarize_apply(results, gate)
        names = results.select { |r| r.outcome.done? || r.outcome.dry_run? }.map { |r| r.candidate.channel.name }
        post_summary("cleanup apply", counts: { "deleted" => names.size }, names: { "deleted" => names }, gate: gate)
      end
    end
  end
end
