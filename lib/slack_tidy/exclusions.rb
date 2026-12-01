# frozen_string_literal: true

module SlackTidy
  # §6.3. Excluded channels appear in reports with the reason and are never written to.
  class Exclusions
    def initialize(config, only: nil, exclude: nil)
      @config = config
      @only = only
      @exclude = exclude
    end

    # --only narrows what the run considers at all.
    def included?(channel)
      @only.nil? || glob?(@only, channel.name)
    end

    def reason(channel)
      cfg = @config["exclusions"]
      return "workspace default channel" if cfg["general_channel"] && channel.is_general
      return "shared externally (Slack Connect)" if cfg["shared_externally"] && channel.is_shared

      pattern = Array(cfg["names"]).find { |p| glob?(p, channel.name) }
      return "name matches '#{pattern}'" if pattern
      return "listed in exclusions.ids" if Array(cfg["ids"]).include?(channel.id)

      min = cfg["min_members"]
      return "has #{channel.member_count} members (exclusions.min_members: #{min})" if min && channel.member_count.to_i >= min

      "excluded by --exclude '#{@exclude}'" if @exclude && glob?(@exclude, channel.name)
    end

    def excluded?(channel) = !reason(channel).nil?

    private

    def glob?(pattern, name)
      File.fnmatch?(pattern, name.to_s, File::FNM_CASEFOLD)
    end
  end
end
