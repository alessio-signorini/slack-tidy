# frozen_string_literal: true

require "zlib"
require "stringio"
require "json"
require "time"

module SlackTidy
  module Slack
    # Public channel activity from the daily analytics files (Enterprise, admin.analytics:read).
    # TODO(verify): date_last_active semantics and field names against your org's analytics export.
    class Analytics
      MISSING_FILE_CODES = %w[file_not_yet_available data_not_available file_not_found data_not_found].freeze
      Row = Struct.new(:date_last_active, :human_count, :bot_count, :last_human_date, :last_bot_date, :days, keyword_init: true)

      def initialize(client, store, lookback_days:)
        @client = client
        @store = store
        @lookback = lookback_days
      end

      attr_reader :lookback

      # Map of channel id to Row aggregated over the lookback window, or nil when no day file is available.
      def activity_map(now)
        days = (1..@lookback).filter_map do |i|
          date = (now.utc - (i * 86_400)).strftime("%Y-%m-%d")
          rows = day(date)
          rows && [date, rows]
        end
        return nil if days.empty?

        aggregate(days)
      end

      # Rows for one day, cached by date (past days never change).
      def day(date)
        cached = @store.analytics_day(date)
        return cached if cached

        rows = download(date)
        @store.save_analytics_day(date, rows) if rows
        rows
      end

      private

      def download(date)
        response = @client.call_full("admin.analytics.getFile", role: :admin, raw: true,
                                                                params: { type: "public_channel", date: date })
        parse(response.body)
      rescue ApiError => e
        raise unless MISSING_FILE_CODES.include?(e.code)

        nil
      end

      def parse(body)
        text = body.to_s.b
        text = Zlib::GzipReader.new(StringIO.new(text)).read if text.start_with?("\x1F\x8B".b)
        text.force_encoding(Encoding::UTF_8).each_line.filter_map do |line|
          line = line.strip
          JSON.parse(line) unless line.empty?
        end
      end

      def aggregate(days)
        map = {}
        days.sort_by(&:first).each do |date, rows|
          rows.each do |row|
            entry = (map[row["channel_id"]] ||= Row.new(human_count: 0, bot_count: 0, days: days.size))
            total = row["messages_posted_count"].to_i
            human = row["messages_posted_by_members_count"].to_i
            entry.human_count += human
            entry.bot_count += [total - human, 0].max
            entry.last_human_date = date if human.positive?
            entry.last_bot_date = date if total > human
            last = row["date_last_active"]
            entry.date_last_active = [entry.date_last_active, last].compact.max
          end
        end
        map
      end
    end
  end
end
