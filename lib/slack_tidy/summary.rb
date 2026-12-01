# frozen_string_literal: true

module SlackTidy
  # --post-summary: a short Block Kit message about what a command did.
  class Summary
    def initialize(context, gate)
      @ctx = context
      @gate = gate
    end

    # counts: {"label" => n}; names: {"action" => [channel names]}
    def post(target, command:, counts:, names: {}, report_path: nil)
      channel_id = resolve(target)
      return unless channel_id

      blocks = build(command, counts, names, report_path)
      fallback = "slack-tidy #{command}#{' (dry run)' if @ctx.dry_run?}"
      outcome = @gate.write(action: "post_summary", count: false, detail: target) do
        @ctx.client.call("chat.postMessage", role: :bot, params: { channel: channel_id, text: fallback, blocks: blocks })
      end
      report(outcome, target)
    end

    private

    def resolve(target)
      return target if target.match?(/\A[CG][A-Z0-9]{6,}\z/)

      channel = @ctx.store.channel_by_name(target)
      return channel.id if channel

      @ctx.logger.warn("Cannot post summary: channel '#{target}' is not in the cache. Use a channel ID or run a scan first.")
      nil
    end

    def build(command, counts, names, report_path)
      title = "slack-tidy #{command}#{' (dry run)' if @ctx.dry_run?}"
      lines = counts.map { |label, n| "• #{label}: *#{n}*" }
      lines << "• degraded: #{@ctx.capabilities.problems.map(&:name).join(', ')}" if @ctx.capabilities.degraded?(Capabilities::ARCHIVE_CAPS)
      blocks = [{ type: "header", text: { type: "plain_text", text: title } },
                { type: "section", text: { type: "mrkdwn", text: lines.join("\n") } }]
      names.each do |action, list|
        next if list.empty?

        shown = list.first(10).map { |n| "##{n}" }.join(", ")
        more = list.size > 10 ? " … and #{list.size - 10} more" : ""
        blocks << { type: "section", text: { type: "mrkdwn", text: "*#{action}:* #{shown}#{more}" } }
      end
      blocks << { type: "context", elements: [{ type: "mrkdwn", text: "A report was saved locally (not linked)." }] } if report_path
      blocks
    end

    def report(outcome, target)
      if outcome.failed?
        @ctx.logger.warn("Could not post summary to #{target}: #{outcome.reason}")
      elsif outcome.dry_run?
        @ctx.logger.info("Would post a summary to #{target}.")
      end
    end
  end
end
