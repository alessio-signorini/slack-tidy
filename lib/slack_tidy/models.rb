# frozen_string_literal: true

require "json"

module SlackTidy
  # Slack timestamps ("1700000000.000100") as epoch floats.
  module Ts
    module_function

    def to_f(value)
      value.nil? || value.to_s.empty? ? nil : value.to_f
    end

    def to_time(value)
      value && Time.at(value).utc
    end

    def format(epoch)
      Kernel.format("%.6f", epoch)
    end

    def age_days(epoch, now)
      epoch && ((now.to_f - epoch) / 86_400.0)
    end

    def date(epoch)
      epoch && Time.at(epoch).utc.strftime("%Y-%m-%d")
    end
  end

  Channel = Struct.new(:id, :name, :is_private, :is_archived, :is_general, :is_shared, :created,
                       :member_count, :is_member, :topic, :purpose, :team_id, :source, keyword_init: true) do
    def private? = is_private ? true : false
    def public? = !private?
    def created_time = created && Time.at(created).utc
  end

  # last_* are epoch floats. unknown: nothing could read activity. human_unknown: bot messages were
  # seen but the data cannot prove that humans were silent for long enough.
  Activity = Struct.new(:channel_id, :last_message_ts, :last_human_ts, :last_bot_ts, :human_count, :bot_count,
                        :unknown, :human_unknown, :bot_names, :source, keyword_init: true) do
    def unknown? = unknown ? true : false

    def self.unknown(channel_id, source = "none")
      new(channel_id: channel_id, unknown: true, human_unknown: true, bot_names: [], source: source)
    end
  end

  Warning = Struct.new(:channel_id, :message_ts, :warned_at, :archive_after, :rule, :run_id, :kept_at,
                       :source, keyword_init: true) do
    def kept? = !kept_at.nil?
  end
end
