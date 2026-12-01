# frozen_string_literal: true

module SlackTidy
  # Every Slack write goes through here (§10.4): dry-run, --limit, exclusions and the audit log.
  # Callers must never call the Slack client for a write outside of Gate#write.
  class SafetyGate
    Outcome = Struct.new(:status, :reason, :value, keyword_init: true) do
      def done? = status == :done
      def dry_run? = status == :dry_run
      def failed? = status == :failed
      def skipped? = status == :skipped
    end

    attr_reader :performed

    def initialize(context, exclusions:, limit:)
      @ctx = context
      @exclusions = exclusions
      @limit = limit
      @performed = 0
    end

    # count: false for writes that belong to an already counted action (invites, acknowledgements, summaries).
    def write(action:, channel: nil, count: true, detail: nil, &)
      reason = channel && @exclusions.reason(channel)
      return Outcome.new(status: :skipped, reason: "excluded: #{reason}") if reason
      return Outcome.new(status: :skipped, reason: "limit of #{@limit} actions reached") if count && @limit && @performed >= @limit

      @performed += 1 if count
      return record(action, channel, "dry_run", detail, Outcome.new(status: :dry_run)) if @ctx.dry_run?

      perform(action, channel, detail, &)
    end

    def limit_reached?
      @limit && @performed >= @limit
    end

    private

    def perform(action, channel, detail)
      value = yield
      record(action, channel, "ok", detail, Outcome.new(status: :done, value: value))
    rescue Slack::ApiError => e
      return record(action, channel, "already_done", detail, Outcome.new(status: :done, reason: e.code)) if idempotent_success?(action, e)

      record(action, channel, "error: #{e.code}", detail, Outcome.new(status: :failed, reason: e.code))
    end

    def idempotent_success?(action, error)
      action.to_s == "archive" && error.code == "already_archived"
    end

    def record(action, channel, result, detail, outcome)
      @ctx.audit.record(action: action, result: result, channel_id: channel&.id, channel_name: channel&.name,
                        **(detail ? { detail: detail } : {}))
      outcome
    end
  end
end
