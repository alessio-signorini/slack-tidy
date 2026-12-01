# frozen_string_literal: true

module SlackTidy
  module Cleanup
    # `cleanup apply`: select, type-to-confirm, export, delete. Never preselects, never deletes non-candidates.
    class Applier
      Result = Struct.new(:candidate, :outcome, :note, keyword_init: true)

      def initialize(context, gate, export_dir:, skip_export: false)
        @ctx = context
        @gate = gate
        @exporter = Exporter.new(context, export_dir)
        @skip_export = skip_export
      end

      def delete(candidate)
        channel = candidate.channel
        path = nil
        unless @ctx.dry_run?
          path = export(channel)
          if path == :failed
            return Result.new(candidate: candidate, outcome: SafetyGate::Outcome.new(status: :skipped, reason: "export failed"),
                              note: "export failed; not deleted")
          end
        end
        outcome = @gate.write(action: "delete", channel: channel, detail: path && { export: path }) do
          # TODO(verify): admin.conversations.delete parameters (channel_id).
          @ctx.client.call("admin.conversations.delete", role: :admin, params: { channel_id: channel.id })
          @ctx.store.remove_channel(channel.id)
        end
        Result.new(candidate: candidate, outcome: outcome, note: path ? "exported to #{path}" : nil)
      end

      private

      def export(channel)
        @exporter.export(channel)
      rescue StandardError => e
        @ctx.logger.error("Export of ##{channel.name} failed: #{e.message}")
        return nil if @skip_export

        :failed
      end
    end
  end
end
