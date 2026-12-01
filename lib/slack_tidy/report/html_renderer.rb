# frozen_string_literal: true

require "erb"
require "cgi"

module SlackTidy
  module Report
    # Renders one self-contained HTML file: inline CSS, JS and SVG, and no external requests.
    class HtmlRenderer
      TEMPLATES = File.expand_path("templates", __dir__)
      SLACK_LINK = "https://app.slack.com/client"
      SOURCE_BADGES = {
        "admin.analytics.getFile" => "analytics", "discovery" => "discovery", "conversations.history" => "history",
        "conversations.members" => "history"
      }.freeze

      def self.render(report)
        new(report).render
      end

      def initialize(report)
        @report = report
      end

      def render
        body = template(@report[:group])
        template("layout", body: body)
      end

      private

      attr_reader :report

      def template(name, **locals)
        path = File.join(TEMPLATES, "#{name}.html.erb")
        context = binding
        locals.each { |key, value| context.local_variable_set(key, value) }
        ERB.new(File.read(path), trim_mode: "-").result(context)
      end

      def h(text) = CGI.escapeHTML(text.to_s)

      def asset(name) = File.read(File.join(TEMPLATES, name))

      def slack_link(channel_id)
        return nil unless report[:team_id] && channel_id

        "#{SLACK_LINK}/#{h(report[:team_id])}/#{h(channel_id)}"
      end

      def source_badge(source)
        label = SOURCE_BADGES.fetch(source.to_s) { source.to_s.empty? ? "unknown" : "metadata-only" }
        "<span class=\"badge src-#{label}\" title=\"#{h(source)}\">#{label}</span>"
      end

      def channel_cell(row)
        name = "#{row[:private] ? '🔒 ' : '# '}#{h(row[:name])}"
        link = slack_link(row[:channel_id])
        link ? "<a href=\"#{link}\" target=\"_blank\" rel=\"noopener\">#{name}</a>" : name
      end

      def sort_value(value) = h(value.nil? ? "" : value)

      def count_text(row)
        "#{row[:human_count] || '-'} / #{row[:bot_count] || '-'}"
      end

      def reason_text(row)
        extra = row[:bot_names].to_a.any? ? " Bots: #{row[:bot_names].join(', ')}." : ""
        "#{row[:reason]}#{extra}"
      end

      def table(id, rows)
        template("_table", table_id: id, rows: rows)
      end

      def badge_class(status) = status.to_s == "available" ? "ok" : "warn"

      def capability_title(entry)
        [entry[:reason], entry[:fix] && "Fix: #{entry[:fix]}"].compact.join(" ")
      end

      def confidence_badge(value)
        return "<span class=\"badge\">heuristic</span>" unless value

        css = if value >= 0.75
                "ok"
              else
                (value >= 0.5 ? "mid" : "warn")
              end
        "<span class=\"badge #{css}\">#{(value * 100).round}% confidence</span>"
      end

      def cluster_overlap(cluster)
        overlap = cluster[:overlap]
        names = cluster[:channels].map { |c| c[:name] }
        if overlap[:channel_ids].size == 2
          shared = overlap[:matrix] && overlap[:matrix][0][1]
          Svg.venn(names[0], names[1], overlap[:sizes][0].to_i, overlap[:sizes][1].to_i, shared)
        else
          Svg.heatmap(names, overlap[:matrix])
        end
      end

      def sparkline(cluster, row)
        max = cluster[:channels].flat_map { |c| c[:weekly] }.max
        Svg.sparkline(row[:weekly], max: max)
      end

      def tags_html(row)
        row[:tags].to_a.map { |t| "<span class=\"tag#{' shared' if row[:shared_tags].to_a.include?(t)}\">#{h(t)}</span>" }.join(" ")
      end
    end
  end
end
