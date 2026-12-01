# frozen_string_literal: true

require "json"
require "time"

module SlackTidy
  # Typed reads and writes over the cache tables. Every row carries scanned_at and source.
  class Store
    def initialize(cache, now: -> { Time.now.utc })
      @cache = cache
      @clock = now
    end

    def stamp = @clock.call.iso8601

    # --- channels ---------------------------------------------------------------------------------
    def save_channel(channel)
      @cache.execute(<<~SQL, channel_params(channel))
        INSERT INTO channels (id, team_id, name, is_private, is_archived, is_general, is_shared, created_at,
                              member_count, topic, purpose, data, scanned_at, source)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET team_id = excluded.team_id, name = excluded.name,
          is_private = excluded.is_private, is_archived = excluded.is_archived, is_general = excluded.is_general,
          is_shared = excluded.is_shared, created_at = excluded.created_at, member_count = excluded.member_count,
          topic = excluded.topic, purpose = excluded.purpose, data = excluded.data,
          scanned_at = excluded.scanned_at, source = excluded.source
      SQL
    end

    def channels
      @cache.execute("SELECT * FROM channels WHERE is_archived = 0 ORDER BY name").map { |r| channel_from(r) }
    end

    def channel(id)
      row = @cache.execute("SELECT * FROM channels WHERE id = ?", [id]).first
      row && channel_from(row)
    end

    def channel_by_name(name)
      row = @cache.execute("SELECT * FROM channels WHERE name = ?", [name.to_s.delete_prefix("#")]).first
      row && channel_from(row)
    end

    def prune_channels(keep_ids)
      channels.each { |c| remove_channel(c.id) unless keep_ids.include?(c.id) }
    end

    def remove_channel(id)
      @cache.execute("DELETE FROM channels WHERE id = ?", [id])
    end

    # --- activity ---------------------------------------------------------------------------------
    def save_activity(activity)
      @cache.execute(<<~SQL, activity_params(activity))
        INSERT INTO activity (channel_id, last_message_ts, last_human_ts, last_bot_ts, human_count, bot_count,
                              unknown, human_unknown, details, scanned_at, source)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(channel_id) DO UPDATE SET last_message_ts = excluded.last_message_ts,
          last_human_ts = excluded.last_human_ts, last_bot_ts = excluded.last_bot_ts,
          human_count = excluded.human_count, bot_count = excluded.bot_count, unknown = excluded.unknown,
          human_unknown = excluded.human_unknown, details = excluded.details,
          scanned_at = excluded.scanned_at, source = excluded.source
      SQL
    end

    def activities
      @cache.execute("SELECT * FROM activity").to_h { |r| [r["channel_id"], activity_from(r)] }
    end

    # --- members ----------------------------------------------------------------------------------
    def save_members(channel_id, user_ids, source)
      @cache.transaction do
        @cache.execute("DELETE FROM members WHERE channel_id = ?", [channel_id])
        user_ids.each do |uid|
          @cache.execute("INSERT OR IGNORE INTO members (channel_id, user_id, scanned_at, source) VALUES (?, ?, ?, ?)",
                         [channel_id, uid, stamp, source])
        end
      end
    end

    # Hash of channel id to an array of user ids, for channels whose members are known.
    def members
      rows = @cache.execute("SELECT channel_id, user_id FROM members")
      rows.group_by { |r| r["channel_id"] }.transform_values { |rs| rs.map { |r| r["user_id"] } }
    end

    def members_known?(channel_id)
      @cache.execute("SELECT 1 FROM scan_state WHERE scan = 'members' AND channel_id = ?", [channel_id]).any?
    end

    def mark_members_known(channel_id)
      mark_done("members", channel_id)
    end

    # --- warnings ---------------------------------------------------------------------------------
    def save_warning(warning)
      @cache.execute(<<~SQL, warning_params(warning))
        INSERT INTO warnings (channel_id, message_ts, warned_at, archive_after, rule, run_id, kept_at, scanned_at, source)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(channel_id, message_ts) DO UPDATE SET warned_at = excluded.warned_at,
          archive_after = excluded.archive_after, rule = excluded.rule, run_id = excluded.run_id,
          kept_at = COALESCE(excluded.kept_at, warnings.kept_at), scanned_at = excluded.scanned_at,
          source = excluded.source
      SQL
    end

    def mark_kept(channel_id, message_ts, kept_at)
      @cache.execute("UPDATE warnings SET kept_at = ? WHERE channel_id = ? AND message_ts = ?",
                     [kept_at.iso8601, channel_id, message_ts])
    end

    # The most recent warning per channel.
    def latest_warnings
      rows = @cache.execute("SELECT * FROM warnings ORDER BY warned_at ASC, message_ts ASC")
      rows.to_h { |r| [r["channel_id"], warning_from(r)] }
    end

    # --- scan bookkeeping -------------------------------------------------------------------------
    # Returns :resumed or :started. An unfinished scan within max_age picks up where it stopped.
    def begin_scan(name, max_age:, force: false)
      started = time_meta("scan.#{name}.started_at")
      completed = time_meta("scan.#{name}.completed_at")
      resumable = started && (completed.nil? || completed < started) && (@clock.call - started) < max_age
      return :resumed if resumable && !force

      @cache.execute("DELETE FROM scan_state WHERE scan = ?", [name])
      @cache.set_meta("scan.#{name}.started_at", stamp)
      :started
    end

    def finish_scan(name)
      @cache.set_meta("scan.#{name}.completed_at", stamp)
    end

    def scan_completed_at(name)
      time_meta("scan.#{name}.completed_at")
    end

    def scan_fresh?(name, max_age)
      done = scan_completed_at(name)
      done ? (@clock.call - done) < max_age : false
    end

    def mark_done(scan, channel_id)
      @cache.execute("INSERT OR REPLACE INTO scan_state (scan, channel_id, completed_at) VALUES (?, ?, ?)",
                     [scan, channel_id, stamp])
    end

    def done?(scan, channel_id)
      @cache.execute("SELECT 1 FROM scan_state WHERE scan = ? AND channel_id = ?", [scan, channel_id]).any?
    end

    # --- analytics day files ----------------------------------------------------------------------
    def analytics_day(date, kind = "public_channel")
      row = @cache.execute("SELECT data FROM analytics_days WHERE date = ? AND kind = ?", [date, kind]).first
      row && JSON.parse(row["data"])
    end

    def save_analytics_day(date, rows, kind = "public_channel")
      @cache.execute("INSERT OR REPLACE INTO analytics_days (date, kind, data, scanned_at, source) VALUES (?, ?, ?, ?, ?)",
                     [date, kind, JSON.generate(rows), stamp, "admin.analytics.getFile"])
    end

    # --- merge samples and LLM profiles -----------------------------------------------------------
    # messages is stored only when cache.store_messages is on; otherwise only the hash is kept.
    def save_merge_sample(channel_id, sample_hash:, last_message_ts:, weekly:, message_count:, source:, messages: nil)
      @cache.execute("INSERT OR REPLACE INTO merge_samples VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                     [channel_id, sample_hash, last_message_ts&.to_s, JSON.generate(weekly), message_count,
                      messages && JSON.generate(messages), stamp, source])
    end

    def merge_samples
      @cache.execute("SELECT * FROM merge_samples").to_h do |r|
        [r["channel_id"], { sample_hash: r["sample_hash"], last_message_ts: r["last_message_ts"],
                            weekly: JSON.parse(r["weekly"] || "[]"), message_count: r["message_count"], source: r["source"],
                            messages: r["messages"] && JSON.parse(r["messages"]) }]
      end
    end

    def profile(channel_id, last_message_ts, prompt_version)
      row = @cache.execute("SELECT profile FROM llm_profiles WHERE channel_id = ? AND last_message_ts = ? AND prompt_version = ?",
                           [channel_id, last_message_ts.to_s, prompt_version]).first
      row && JSON.parse(row["profile"])
    end

    def save_profile(channel_id, last_message_ts, prompt_version, profile, sample_hash: nil)
      @cache.execute("INSERT OR REPLACE INTO llm_profiles VALUES (?, ?, ?, ?, ?, ?, ?)",
                     [channel_id, last_message_ts.to_s, prompt_version, sample_hash, JSON.generate(profile), stamp,
                      "llm"])
    end

    private

    def time_meta(key)
      value = @cache.meta(key)
      value && Time.parse(value)
    end

    def channel_params(c)
      [c.id, c.team_id, c.name, bool(c.is_private), bool(c.is_archived), bool(c.is_general), bool(c.is_shared),
       c.created, c.member_count, c.topic, c.purpose, JSON.generate("is_member" => c.is_member), stamp, c.source.to_s]
    end

    def channel_from(r)
      data = JSON.parse(r["data"] || "{}")
      Channel.new(id: r["id"], name: r["name"], is_private: r["is_private"] == 1, is_archived: r["is_archived"] == 1,
                  is_general: r["is_general"] == 1, is_shared: r["is_shared"] == 1, created: r["created_at"],
                  member_count: r["member_count"], is_member: data["is_member"], topic: r["topic"],
                  purpose: r["purpose"], team_id: r["team_id"], source: r["source"])
    end

    def activity_params(a)
      [a.channel_id, a.last_message_ts&.to_s, a.last_human_ts&.to_s, a.last_bot_ts&.to_s, a.human_count, a.bot_count,
       bool(a.unknown), bool(a.human_unknown), JSON.generate("bot_names" => a.bot_names || []), stamp, a.source.to_s]
    end

    def activity_from(r)
      details = JSON.parse(r["details"] || "{}")
      Activity.new(channel_id: r["channel_id"], last_message_ts: Ts.to_f(r["last_message_ts"]),
                   last_human_ts: Ts.to_f(r["last_human_ts"]), last_bot_ts: Ts.to_f(r["last_bot_ts"]),
                   human_count: r["human_count"], bot_count: r["bot_count"], unknown: r["unknown"] == 1,
                   human_unknown: r["human_unknown"] == 1, bot_names: details["bot_names"] || [], source: r["source"])
    end

    def warning_params(w)
      [w.channel_id, w.message_ts.to_s, w.warned_at.iso8601, w.archive_after.iso8601, w.rule.to_s, w.run_id,
       w.kept_at&.iso8601, stamp, w.source.to_s]
    end

    def warning_from(r)
      Warning.new(channel_id: r["channel_id"], message_ts: r["message_ts"], warned_at: Time.parse(r["warned_at"]),
                  archive_after: Time.parse(r["archive_after"]), rule: r["rule"], run_id: r["run_id"],
                  kept_at: r["kept_at"] && Time.parse(r["kept_at"]), source: r["source"])
    end

    def bool(value) = value ? 1 : 0
  end
end
