# frozen_string_literal: true

require "tty-table"

module SlackTidy
  # Terminal rendering of capabilities: the per-command header and the doctor matrix.
  module CapabilityReport
    LABELS = {
      bot: "Bot token", admin: "Admin token", analytics: "Analytics API", discovery: "Discovery API",
      llm: "LLM", enterprise: "Enterprise org"
    }.freeze
    ICONS = { ok: "✓", partial: "⚠", missing: "✗" }.freeze

    module_function

    # One line per capability that matters for the command: green ✓ or yellow ⚠ with the fix.
    def header(caps, names, pastel)
      names.filter_map do |name|
        entry = caps[name]
        next unless entry

        if entry.available?
          pastel.green("✓ #{LABELS[name]}")
        else
          detail = [entry.reason, entry.fix && "fix: #{entry.fix}"].compact.join(" — ")
          pastel.yellow("⚠ #{LABELS[name]}: #{detail}")
        end
      end
    end

    def matrix(caps, pastel)
      rows = caps.features.map do |f|
        color = { ok: :green, partial: :yellow, missing: :red }.fetch(f.status)
        [pastel.public_send(color, ICONS[f.status]), f.name, f.source || "-",
         [f.note, f.fix && "fix: #{f.fix}"].compact.join("; ")]
      end
      TTY::Table.new(header: ["", "Feature", "Source", "Notes"], rows: rows).render(:basic, multiline: true, padding: [0, 1], resize: false, width: 400)
    end

    def to_h(caps)
      {
        capabilities: caps.entries.transform_values { |e| { status: e.status, reason: e.reason, fix: e.fix } },
        features: caps.features.map(&:to_h)
      }
    end
  end
end
