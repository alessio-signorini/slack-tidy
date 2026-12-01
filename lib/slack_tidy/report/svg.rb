# frozen_string_literal: true

require "cgi"

module SlackTidy
  module Report
    # Inline SVG snippets. Colors come from CSS variables so they follow light and dark mode.
    module Svg
      module_function

      def h(text) = CGI.escapeHTML(text.to_s)

      # Weekly counts as an area-and-line sparkline. All sparklines in a cluster share max so they align.
      def sparkline(counts, max:, width: 180, height: 32)
        return "<span class=\"muted\">no data</span>" if counts.empty? || max.to_i.zero?

        step = counts.size > 1 ? width.fdiv(counts.size - 1) : width
        points = counts.each_with_index.map { |c, i| [(i * step).round(1), (height - 2 - ((height - 4) * c.fdiv(max))).round(1)] }
        line = points.map { |x, y| "#{x},#{y}" }.join(" ")
        area = "0,#{height} #{line} #{width},#{height}"
        "<svg class=\"spark\" width=\"#{width}\" height=\"#{height}\" viewBox=\"0 0 #{width} #{height}\" role=\"img\" " \
          "aria-label=\"weekly sampled messages\"><title>#{h(counts.join(', '))}</title>" \
          "<polygon points=\"#{area}\" fill=\"var(--accent)\" fill-opacity=\"0.18\"/>" \
          "<polyline points=\"#{line}\" fill=\"none\" stroke=\"var(--accent)\" stroke-width=\"1.5\"/></svg>"
      end

      # Two circles sized by member count and overlapped in proportion to the shared members.
      def venn(name_a, name_b, size_a, size_b, shared)
        return "<p class=\"muted\">Member lists are not readable, so overlap is unknown.</p>" if shared.nil?

        scale = 60.0 / Math.sqrt([size_a, size_b, 1].max)
        ra = Math.sqrt(size_a) * scale
        rb = Math.sqrt(size_b) * scale
        fraction = [size_a, size_b].min.zero? ? 0 : shared.fdiv([size_a, size_b].min)
        distance = ((ra + rb) * (1 - fraction)) + ([ra - rb, rb - ra].max * fraction)
        width = (ra + distance + rb + 20).round
        cy = 70
        cxa = ra + 10
        cxb = cxa + distance
        "<svg class=\"venn\" width=\"#{[width, 240].max}\" height=\"140\" viewBox=\"0 0 #{[width, 240].max} 140\" role=\"img\" aria-label=\"member overlap\">" \
          "<circle cx=\"#{cxa.round(1)}\" cy=\"#{cy}\" r=\"#{ra.round(1)}\" fill=\"var(--accent)\" fill-opacity=\"0.25\" stroke=\"var(--accent)\"/>" \
          "<circle cx=\"#{cxb.round(1)}\" cy=\"#{cy}\" r=\"#{rb.round(1)}\" fill=\"var(--accent2)\" fill-opacity=\"0.25\" stroke=\"var(--accent2)\"/>" \
          "<text x=\"#{(cxa - (ra / 2)).round(1)}\" y=\"#{cy}\" text-anchor=\"middle\" class=\"vlabel\">#{size_a - shared}</text>" \
          "<text x=\"#{((cxa + cxb) / 2).round(1)}\" y=\"#{cy}\" text-anchor=\"middle\" class=\"vlabel\">#{shared}</text>" \
          "<text x=\"#{(cxb + (rb / 2)).round(1)}\" y=\"#{cy}\" text-anchor=\"middle\" class=\"vlabel\">#{size_b - shared}</text>" \
          "<text x=\"#{cxa.round(1)}\" y=\"134\" text-anchor=\"middle\" class=\"vname\">#{h(name_a)}</text>" \
          "<text x=\"#{cxb.round(1)}\" y=\"134\" text-anchor=\"middle\" class=\"vname\">#{h(name_b)}</text></svg>"
      end

      # Jaccard heatmap with member counts on the diagonal.
      def heatmap(names, matrix)
        return "<p class=\"muted\">Member lists are not readable for every channel, so overlap is unknown.</p>" unless matrix

        cell = 34
        label = 110
        size = label + (cell * names.size)
        rects = +""
        matrix.each_with_index do |row, i|
          row.each_with_index do |inter, j|
            union = matrix[i][i] + matrix[j][j] - inter
            value = i == j || union.zero? ? 1.0 : inter.fdiv(union)
            rects << "<rect x=\"#{label + (j * cell)}\" y=\"#{label + (i * cell)}\" width=\"#{cell - 2}\" height=\"#{cell - 2}\" " \
                     "fill=\"var(--accent)\" fill-opacity=\"#{(0.08 + (value * 0.8)).round(2)}\"><title>#{h(names[i])} / #{h(names[j])}: #{inter} shared</title></rect>" \
                     "<text x=\"#{label + (j * cell) + (cell / 2) - 1}\" y=\"#{label + (i * cell) + (cell / 2) + 3}\" text-anchor=\"middle\" class=\"vname\">#{inter}</text>"
          end
        end
        labels = names.each_with_index.map do |name, i|
          short = h(name.length > 14 ? "#{name[0, 13]}…" : name)
          "<text x=\"#{label - 4}\" y=\"#{label + (i * cell) + (cell / 2) + 3}\" text-anchor=\"end\" class=\"vname\">#{short}</text>" \
            "<text transform=\"translate(#{label + (i * cell) + (cell / 2)},#{label - 4}) rotate(-45)\" class=\"vname\">#{short}</text>"
        end.join
        "<svg class=\"heat\" width=\"#{size}\" height=\"#{size}\" viewBox=\"0 0 #{size} #{size}\" role=\"img\" aria-label=\"member overlap matrix\">#{labels}#{rects}</svg>"
      end
    end
  end
end
