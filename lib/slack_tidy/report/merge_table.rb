# frozen_string_literal: true

require "tty-table"

module SlackTidy
  module Report
    # Terminal view of a merge plan: one block per cluster, then misused channels.
    module MergeTable
      module_function

      def render(report, pastel)
        out = [pastel.bold("#{report[:title]}  (#{report[:generated_at]})")]
        out << pastel.yellow("⚠ #{report[:banner]}") if report[:banner]
        out.concat(report[:notes].map { |n| pastel.yellow("⚠ #{n}") })
        report[:clusters].each { |c| out.push("", cluster(c, pastel)) }
        out.push("", misused(report[:misused], pastel)) if report[:misused].any?
        out << ""
        out << "Clusters: #{report[:clusters].size} | Misused channels: #{report[:misused].size}"
        out.join("\n")
      end

      def cluster(data, pastel)
        confidence = data[:confidence] ? "confidence #{(data[:confidence] * 100).round}%" : "heuristic score #{data[:score]}"
        title = [data[:recommendation]&.upcase || "SUGGESTION", data[:proposed_name] && "as ##{data[:proposed_name]}", "(#{confidence})"].compact.join(" ")
        lines = [pastel.bold("Cluster #{data[:id]}: #{title}")]
        lines << "  #{data[:reason]}" if data[:reason]
        lines << pastel.yellow("  LLM judgment failed: #{data[:llm_error]}") if data[:llm_failed]
        rows = data[:channels].map do |c|
          [(data[:target_channel_id] == c[:channel_id] ? "★ " : "") + (c[:private] ? "🔒 " : "# ") + c[:name].to_s, c[:members] || "-", c[:created] || "-",
           c[:last_human] || "-", "#{c[:human_count] || '-'}/#{c[:bot_count] || '-'}", TableRenderer.truncate(c[:summary], 50),
           (c[:tags] || []).first(5).join(", ")]
        end
        header = ["Channel", "Members", "Created", "Last human", "Human/bot", "Summary", "Tags"]
        lines << TTY::Table.new(header: header, rows: rows).render(:basic, padding: [0, 1], resize: false, width: 400)
        lines.join("\n")
      end

      def misused(rows, pastel)
        body = rows.map { |r| ["##{r[:name]}", TableRenderer.truncate(r[:misuse_note], 70), r[:suggested_name] || "-"] }
        [pastel.bold("Channels whose name does not fit their content (#{rows.size})"),
         TTY::Table.new(header: ["Channel", "Note", "Suggested name"], rows: body).render(:basic, padding: [0, 1], resize: false, width: 400)].join("\n")
      end
    end
  end
end
