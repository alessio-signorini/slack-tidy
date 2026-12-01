# frozen_string_literal: true

require "fileutils"

module SlackTidy
  module Report
    # Applies --format, --output and --open to a report hash. With --json, stdout gets JSON only.
    class Output
      FORMATS = %w[table json html all].freeze

      def initialize(context, options)
        @ctx = context
        @options = options
      end

      def emit(report)
        format = @ctx.json? ? "json" : (@options[:format] || "all")
        @ctx.emit_json(report) if format == "json"
        @ctx.out.puts(render_table(report)) if %w[table all].include?(format)
        %w[html all].include?(format) ? write_html(report) : nil
      end

      private

      def render_table(report)
        (report[:group] == "merge" ? MergeTable : TableRenderer).render(report, @ctx.pastel)
      end

      def write_html(report)
        unless defined?(HtmlRenderer)
          @ctx.logger.warn("HTML reports are not available in this build.")
          return nil
        end
        path = @options[:output] || File.join(@ctx.config.reports_dir, "#{report[:group]}-#{@ctx.now.strftime('%Y%m%d-%H%M%S')}.html")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, HtmlRenderer.render(report))
        @ctx.logger.success("HTML report written to #{path}")
        open_file(path) if @options[:open]
        path
      end

      def open_file(path)
        opener = %w[xdg-open open].find { |cmd| system("which #{cmd} > /dev/null 2>&1") }
        return @ctx.logger.warn("No OS opener found; open #{path} manually.") unless opener

        system(opener, path, out: File::NULL, err: File::NULL)
      end
    end
  end
end
