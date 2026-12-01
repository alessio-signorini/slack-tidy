# frozen_string_literal: true

require "json"
require "fileutils"
require "time"

module SlackTidy
  # One JSON line per write action. Dry-run actions are recorded too, flagged as such.
  class AuditLog
    ACTIONS = %w[warn keep_ack archive delete invite_bot post_summary].freeze

    attr_reader :path, :run_id

    def initialize(path:, run_id:, dry_run: false)
      @path = path
      @run_id = run_id
      @dry_run = dry_run
    end

    def record(action:, result:, channel_id: nil, channel_name: nil, **extra)
      raise ArgumentError, "unknown audit action #{action}" unless ACTIONS.include?(action.to_s)

      entry = {
        timestamp: Time.now.utc.iso8601(3), run_id: run_id, channel_id: channel_id,
        channel_name: channel_name, action: action.to_s, result: result.to_s, dry_run: @dry_run
      }.merge(extra)
      FileUtils.mkdir_p(File.dirname(path))
      File.open(path, "a") { |file| file.puts(JSON.generate(entry)) }
      entry
    end
  end
end
