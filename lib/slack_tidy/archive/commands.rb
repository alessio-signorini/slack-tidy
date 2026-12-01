# frozen_string_literal: true

require "tty-table"

module SlackTidy
  module Archive
    # Entry points for `slack-tidy archive ...`. Each returns an exit code.
    class Commands
      include CommandSupport

      def initialize(context)
        @ctx = context
      end

      def scan
        header(Capabilities::ARCHIVE_CAPS)
        result = run_scan(force: @ctx.options[:refresh])
        @ctx.logger.success("Scanned #{result.channels.size} channels (#{result.source}).")
        result.notes.each { |n| @ctx.logger.warn(n) }
        @ctx.logger.warn("Activity unknown for #{result.unknown} channels; they will never be auto-warned.") if result.unknown.positive?
        exit_code_for(@ctx.capabilities.degraded?(Capabilities::ARCHIVE_CAPS) || result.notes.any?)
      end

      def plan
        header(Capabilities::ARCHIVE_CAPS)
        ensure_scan(Scanner::SCAN) { run_scan }
        plan = build_plan
        report = ReportBuilder.build(@ctx, plan)
        path = emit_report(report)
        post_summary("archive plan", counts: summary_counts(report), names: summary_names(report), report_path: path)
        exit_code_for(plan.degraded?)
      end

      def warn
        header(Capabilities::ARCHIVE_CAPS)
        ensure_scan(Scanner::SCAN) { run_scan }
        plan = build_plan(live_keep_check: false)
        targets = plan.bucket(:will_warn).first(write_limit)
        gate = new_gate
        results = []
        if targets.empty?
          @ctx.logger.info("Nothing to warn.")
        else
          show_actions(targets.map { |e| [e.channel.name, "warn", "#{e.reason}; last activity #{Ts.date(e.activity&.last_message_ts) || '?'}"] })
          @ctx.confirm("Proceed with #{targets.size} actions?")
          results = Warner.new(@ctx, gate).run(targets)
          report_results(results, done: "warned", dry: "would warn")
        end
        post_summary("archive warn", counts: { "will warn" => plan.bucket(:will_warn).size, "warned" => count(results, :done) },
                                     gate: gate, names: { "warned" => names(results, %i[done dry_run]) })
        exit_code_for(plan.degraded? || results.any? { |r| r.outcome.failed? })
      end

      def apply
        header(Capabilities::ARCHIVE_CAPS)
        ensure_scan(Scanner::SCAN) { run_scan }
        plan = build_plan
        ready = plan.bucket(:ready)
        acks = plan.bucket(:kept).select { |e| e.warning && !e.warning.kept? }
        blocked = plan.bucket(:cannot_act).select(&:warning)
        gate = new_gate
        results = apply_actions(gate, ready, acks)
        blocked.each { |e| @ctx.logger.warn("Cannot verify/archive ##{e.channel.name}: #{e.reason}") }
        counts = { "archived" => count(results, :done, :archive), "kept" => count(results, :done, :keep_ack), "cannot verify" => blocked.size }
        post_summary("archive apply", counts: counts, gate: gate, names: { "archived" => names(results, %i[done dry_run], :archive) })
        exit_code_for(plan.degraded? || blocked.any? || results.any? { |r| r.outcome.failed? })
      end

      private

      def run_scan(force: false)
        Scanner.new(@ctx).run(force: force)
      end

      def build_plan(live_keep_check: true)
        keep = live_keep_check ? KeepSignal.new(@ctx.client, @ctx.capabilities) : nil
        Planner.new(@ctx, exclusions: exclusions, keep_signal: keep, include_bot_only: @ctx.options[:include_bot_only]).build
      end

      def apply_actions(gate, ready, acks)
        if ready.empty? && acks.empty?
          @ctx.logger.info("Nothing to archive or acknowledge.")
          return []
        end
        show_actions(ready.first(write_limit).map { |e| [e.channel.name, "archive", e.reason] } + acks.map { |e| [e.channel.name, "keep", e.reason] })
        @ctx.confirm("Proceed with #{[ready.size, write_limit].min + acks.size} actions?")
        applier = Applier.new(@ctx, gate)
        results = acks.map { |e| applier.acknowledge(e) } + ready.map { |e| applier.archive(e) }
        report_results(results, done: "done", dry: "would do")
        results
      end

      def new_gate
        SafetyGate.new(@ctx, exclusions: exclusions, limit: write_limit)
      end

      def show_actions(rows)
        banner = @ctx.dry_run? ? @ctx.pastel.yellow("DRY RUN: no changes will be made.") : nil
        @ctx.out.puts(banner) if banner
        @ctx.out.puts(TTY::Table.new(header: %w[Channel Action Detail], rows: rows).render(:basic, padding: [0, 1], resize: false, width: 400))
      end

      def report_results(results, done:, dry:)
        results.each do |r|
          name = "##{r.entry.channel.name}"
          line = if r.outcome.done? then @ctx.pastel.green("✓ #{done} #{name}") + " (#{r.note})"
                 elsif r.outcome.dry_run? then "• #{dry} #{name} (#{r.note})"
                 else @ctx.pastel.yellow("⚠ #{name}: #{r.outcome.reason || r.note}")
                 end
          @ctx.out.puts(line)
        end
      end

      def count(results, status, action = nil)
        results.count { |r| r.outcome.status == status && (action.nil? || r.action == action) }
      end

      def names(results, statuses, action = nil)
        results.select { |r| statuses.include?(r.outcome.status) && (action.nil? || r.action == action) }
               .map { |r| r.entry.channel.name }
      end

      def summary_counts(report)
        report[:buckets].to_h { |b| [b[:title], b[:rows].size] }
      end

      def summary_names(report)
        report[:buckets].select { |b| %i[ready will_warn].include?(b[:id]) }.to_h { |b| [b[:title], b[:rows].map { |r| r[:name] }] }
      end
    end
  end
end
