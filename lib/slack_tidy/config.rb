# frozen_string_literal: true

require "yaml"

module SlackTidy
  # Effective configuration. Precedence: CLI flag > env var > config file > default.
  # Every leaf key can be set with SLACK_TIDY_<SECTION>_<KEY>, e.g. SLACK_TIDY_ARCHIVE_GRACE_DAYS.
  class Config
    DEFAULTS = {
      "data_dir" => nil,
      "reports_dir" => nil,
      "exports_dir" => nil,
      "max_age" => "24h",
      "limit" => nil,
      "archive" => {
        "inactive_days" => 90,
        "human_inactive_days" => 90,
        "grace_days" => 7,
        "keep_cooldown_days" => 90,
        "min_channel_age_days" => 30,
        "invite_bot_to_private" => false,
        "warn_bot_only" => false,
        "max_actions_per_run" => 50,
        "warning_template" => nil
      },
      "exclusions" => {
        "general_channel" => true,
        "shared_externally" => true,
        "names" => %w[announce-* it-* legal-* hr-*],
        "ids" => [],
        "min_members" => nil
      },
      "cleanup" => {
        "rules" => { "zero_member_private" => { "enabled" => true } }
      },
      "analytics" => { "lookback_days" => 30 },
      "cache" => { "store_messages" => false },
      "http" => {
        "connect_timeout" => 10,
        "read_timeout" => 60,
        "llm_read_timeout" => 180,
        "max_attempts" => 5,
        "tier2_concurrency" => 1,
        "tier3_concurrency" => 3
      },
      "llm" => {
        "provider" => nil,
        "max_channels_per_run" => 1000,
        "concurrency" => 4,
        "confirm_above_tokens" => 2_000_000
      },
      "merge" => {
        "sample_messages" => 50,
        "sample_days" => 90,
        "max_chars_per_message" => 500,
        "max_tokens_per_channel" => 3000,
        "pair_threshold" => 0.35,
        "max_cluster_size" => 6,
        "top_k_overlap" => 10,
        "weights" => {
          "member_jaccard" => 0.35,
          "member_containment" => 0.25,
          "tag_jaccard" => 0.25,
          "name_similarity" => 0.15
        }
      }
    }.freeze

    POSITIVE_INTEGERS = %w[
      archive.inactive_days archive.human_inactive_days archive.grace_days
      archive.keep_cooldown_days archive.min_channel_age_days archive.max_actions_per_run
      analytics.lookback_days http.max_attempts llm.max_channels_per_run llm.concurrency
      merge.sample_messages merge.sample_days merge.max_chars_per_message
      merge.max_tokens_per_channel merge.max_cluster_size
    ].freeze

    DURATION_UNITS = { "s" => 1, "m" => 60, "h" => 3600, "d" => 86_400 }.freeze

    attr_reader :values, :path

    def self.load(path: nil, env: ENV, cli: {})
      resolved = resolve_path(path, env)
      file = read_file(resolved)
      config = new(values: build(file, env, cli), path: resolved, env: env)
      config.validate!
      config
    end

    def self.resolve_path(explicit, env)
      return explicit if explicit

      from_env = env["SLACK_TIDY_CONFIG"].to_s
      return from_env unless from_env.empty?

      File.exist?("slack-tidy.yml") ? "slack-tidy.yml" : nil
    end

    def self.read_file(path)
      return {} unless path
      unless File.exist?(path)
        raise ConfigError.new("Config file not found: #{path}",
                              hint: "Check --config or SLACK_TIDY_CONFIG.")
      end

      data = YAML.safe_load_file(path, permitted_classes: [Symbol]) || {}
      raise ConfigError, "Config file #{path} must contain a YAML mapping." unless data.is_a?(Hash)

      stringify(data)
    rescue Psych::SyntaxError => e
      raise ConfigError.new("Config file #{path} is not valid YAML: #{e.message}", hint: "Fix the syntax and retry.")
    end

    def self.build(file, env, cli)
      merged = deep_merge(deep_dup(DEFAULTS), file)
      apply_env!(merged, env)
      deep_merge(merged, stringify(cli))
    end

    def self.apply_env!(hash, env, prefix = ["SLACK_TIDY"])
      hash.each do |key, value|
        name = prefix + [key.upcase]
        if value.is_a?(Hash) && !value.empty?
          apply_env!(value, env, name)
        else
          raw = env[name.join("_")]
          hash[key] = coerce(raw, value) unless raw.nil? || raw.empty?
        end
      end
    end

    def self.coerce(raw, current)
      case current
      when true, false then %w[1 true yes on].include?(raw.downcase)
      when Integer, nil then Integer(raw, exception: false) || raw
      when Float then Float(raw, exception: false) || raw
      when Array then raw.split(",").map(&:strip).reject(&:empty?)
      else raw
      end
    end

    def self.deep_merge(base, other)
      base.merge(other) do |_key, old, new|
        # A section header whose options are all commented out parses as nil: keep the defaults.
        next old if new.nil? && old.is_a?(Hash)

        old.is_a?(Hash) && new.is_a?(Hash) ? deep_merge(old, new) : new
      end
    end

    def self.deep_dup(value)
      case value
      when Hash then value.transform_values { |v| deep_dup(v) }
      when Array then value.map { |v| deep_dup(v) }
      else value
      end
    end

    def self.stringify(value)
      case value
      when Hash then value.to_h { |k, v| [k.to_s, stringify(v)] }
      else value
      end
    end

    def self.parse_duration(value)
      return value if value.is_a?(Integer)

      match = value.to_s.strip.match(/\A(\d+)\s*([smhd])?\z/)
      raise ConfigError.new("Invalid duration '#{value}'", hint: "Use forms like 30m, 24h or 7d.") unless match

      match[1].to_i * DURATION_UNITS.fetch(match[2] || "s")
    end

    def initialize(values:, path: nil, env: ENV)
      @values = values
      @path = path
      @env = env
    end

    def dig(*keys)
      values.dig(*keys.flatten.map(&:to_s))
    end

    def [](key)
      dig(*key.to_s.split("."))
    end

    def data_dir
      values["data_dir"] || ".slack-tidy"
    end

    def reports_dir
      values["reports_dir"] || File.join(".", "reports")
    end

    def exports_dir
      values["exports_dir"] || File.join(".", "exports")
    end

    def max_age_seconds
      self.class.parse_duration(values["max_age"])
    end

    def write_limit
      values["limit"] || self["archive.max_actions_per_run"]
    end

    def validate!
      POSITIVE_INTEGERS.each do |key|
        value = self[key]
        next if value.is_a?(Integer) && value.positive?

        raise ConfigError.new("Config key '#{key}' must be a positive integer (got #{value.inspect}).",
                              hint: "Fix it in the config file or its SLACK_TIDY_ env override.")
      end
      validate_limit!
      max_age_seconds
    end

    # Flattened view with secret-looking keys masked and derived paths and limit resolved, for `doctor`.
    def effective
      resolved = values.merge("data_dir" => data_dir, "reports_dir" => reports_dir, "exports_dir" => exports_dir,
                              "limit" => write_limit)
      flatten_values(resolved)
    end

    private

    def flatten_values(hash, prefix = nil)
      hash.each_with_object({}) do |(key, value), out|
        name = [prefix, key].compact.join(".")
        if value.is_a?(Hash) && !value.empty?
          out.merge!(flatten_values(value, name))
        else
          out[name] = name.match?(Redactor::SENSITIVE_PARAMS) ? Redactor::MASK : value
        end
      end
    end

    def validate_limit!
      limit = values["limit"]
      return if limit.nil? || (limit.is_a?(Integer) && limit >= 0)

      raise ConfigError.new("'limit' must be a non-negative integer (got #{limit.inspect}).", hint: "Use --limit N.")
    end
  end
end
