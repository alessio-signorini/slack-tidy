# frozen_string_literal: true

module SlackTidy
  module CLI
    class Cache < Thor
      include Common

      desc "info", "Show the local cache location, size and row counts"
      long_desc examples("slack-tidy cache info", "slack-tidy cache info --json")
      def info
        details = context.cache.info
        if context.json?
          context.emit_json(details)
        else
          puts "Path:           #{details[:path]}"
          puts "Size:           #{details[:size_bytes]} bytes"
          puts "Schema version: #{details[:schema_version]}"
          details[:rows].each { |table, count| puts format("  %-<table>-15s %<count>d", table: table, count: count) }
        end
      end

      desc "clear", "Wipe the local cache (state of record lives in Slack)"
      long_desc examples("slack-tidy cache clear --yes")
      def clear
        context.confirm("Delete all cached data in #{context.cache.path}?")
        context.cache.clear
        context.logger.success("Cache cleared.")
      end
    end
  end
end
