# frozen_string_literal: true

require "tty-table"

module SlackTidy
  module Report
    # Terminal tables, one per bucket, most actionable first.
    module TableRenderer
      HEADER = ["Channel", "Members", "Created", "Last activity", "Last human", "Source", "Detail"].freeze
      DETAIL_WIDTH = 70

      module_function

      def render(report, pastel)
        out = [pastel.bold("#{report[:title]}  (#{report[:generated_at]})")]
        out.concat(report[:notes].map { |n| pastel.yellow("⚠ #{n}") })
        report[:buckets].each do |bucket|
          next if bucket[:rows].empty?

          out << ""
          out << pastel.bold("#{bucket[:title]} (#{bucket[:rows].size})")
          out << table(bucket[:rows])
        end
        out << ""
        out << summary(report)
        out.join("\n")
      end

      def table(rows)
        body = rows.map do |r|
          [(r[:private] ? "🔒 " : "# ") + r[:name].to_s, r[:members] || "-", r[:created] || "-", r[:last_activity] || "-",
           r[:last_human] || "-", r[:source] || "-", truncate(r[:reason])]
        end
        TTY::Table.new(header: HEADER, rows: body).render(:basic, padding: [0, 1], resize: false, width: 400)
      end

      def truncate(text, width = DETAIL_WIDTH)
        text = text.to_s
        text.length > width ? "#{text[0, width - 1]}…" : text
      end

      def summary(report)
        report[:buckets].map { |b| "#{b[:title]}: #{b[:rows].size}" }.join(" | ")
      end
    end
  end
end
