# frozen_string_literal: true

require "sqlite3"
require "fileutils"

module SlackTidy
  # Thin data layer over SQLite. The cache is disposable: state of record lives in Slack.
  class Cache
    SCHEMA_VERSION = 3

    SCHEMA = <<~SQL
      CREATE TABLE IF NOT EXISTS meta (
        key TEXT PRIMARY KEY, value TEXT
      );
      CREATE TABLE IF NOT EXISTS runs (
        run_id TEXT PRIMARY KEY, command TEXT NOT NULL, dry_run INTEGER NOT NULL DEFAULT 0,
        started_at TEXT NOT NULL, finished_at TEXT, status TEXT
      );
      CREATE TABLE IF NOT EXISTS channels (
        id TEXT PRIMARY KEY, team_id TEXT, name TEXT, is_private INTEGER, is_archived INTEGER,
        is_general INTEGER, is_shared INTEGER, created_at INTEGER, member_count INTEGER,
        topic TEXT, purpose TEXT, data TEXT, scanned_at TEXT NOT NULL, source TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS members (
        channel_id TEXT NOT NULL, user_id TEXT NOT NULL, scanned_at TEXT NOT NULL, source TEXT NOT NULL,
        PRIMARY KEY (channel_id, user_id)
      );
      CREATE TABLE IF NOT EXISTS activity (
        channel_id TEXT PRIMARY KEY, last_message_ts TEXT, last_human_ts TEXT, last_bot_ts TEXT,
        human_count INTEGER, bot_count INTEGER, unknown INTEGER NOT NULL DEFAULT 0,
        human_unknown INTEGER NOT NULL DEFAULT 0, details TEXT,
        scanned_at TEXT NOT NULL, source TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS analytics_days (
        date TEXT NOT NULL, kind TEXT NOT NULL, data TEXT NOT NULL, scanned_at TEXT NOT NULL,
        source TEXT NOT NULL, PRIMARY KEY (date, kind)
      );
      CREATE TABLE IF NOT EXISTS warnings (
        channel_id TEXT NOT NULL, message_ts TEXT NOT NULL, warned_at TEXT NOT NULL,
        archive_after TEXT NOT NULL, rule TEXT, run_id TEXT, kept_at TEXT,
        scanned_at TEXT NOT NULL, source TEXT NOT NULL, PRIMARY KEY (channel_id, message_ts)
      );
      CREATE TABLE IF NOT EXISTS llm_profiles (
        channel_id TEXT NOT NULL, last_message_ts TEXT NOT NULL, prompt_version TEXT NOT NULL,
        sample_hash TEXT, profile TEXT NOT NULL, scanned_at TEXT NOT NULL, source TEXT NOT NULL,
        PRIMARY KEY (channel_id, last_message_ts, prompt_version)
      );
      CREATE TABLE IF NOT EXISTS merge_samples (
        channel_id TEXT PRIMARY KEY, sample_hash TEXT, last_message_ts TEXT, weekly TEXT,
        message_count INTEGER, messages TEXT, scanned_at TEXT NOT NULL, source TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS scan_state (
        scan TEXT NOT NULL, channel_id TEXT NOT NULL, completed_at TEXT NOT NULL,
        PRIMARY KEY (scan, channel_id)
      );
    SQL

    TABLES = %w[meta runs channels members activity analytics_days warnings llm_profiles merge_samples
                scan_state].freeze

    attr_reader :path, :db

    def initialize(data_dir)
      FileUtils.mkdir_p(data_dir)
      @path = File.join(data_dir, "cache.sqlite3")
      @db = SQLite3::Database.new(path)
      @db.results_as_hash = true
      migrate
    end

    def execute(sql, params = [])
      db.execute(sql, params)
    end

    def transaction(&)
      db.transaction(&)
    end

    def schema_version
      row = execute("SELECT value FROM meta WHERE key = 'schema_version'").first
      row && row["value"].to_i
    end

    def meta(key)
      execute("SELECT value FROM meta WHERE key = ?", [key]).first&.fetch("value")
    end

    def set_meta(key, value)
      execute("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
              [key, value.to_s])
    end

    def info
      counts = TABLES.reject { |t| t == "meta" }.to_h do |table|
        [table, execute("SELECT COUNT(*) AS n FROM #{table}").first["n"]]
      end
      { path: path, size_bytes: File.size(path), schema_version: schema_version, rows: counts }
    end

    # Drops all cached data and recreates an empty schema.
    def clear
      TABLES.each { |table| execute("DROP TABLE IF EXISTS #{table}") }
      migrate
    end

    def close
      db.close unless db.closed?
    end

    private

    # The cache is disposable, so an older schema is simply rebuilt.
    def migrate
      db.execute_batch("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)")
      TABLES.each { |table| db.execute("DROP TABLE IF EXISTS #{table}") } if schema_version && schema_version != SCHEMA_VERSION
      db.execute_batch(SCHEMA)
      set_meta("schema_version", SCHEMA_VERSION)
    end
  end
end
