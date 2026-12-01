# frozen_string_literal: true

require "json"
require "zlib"
require "stringio"
require "uri"

# A WebMock-backed Slack workspace driven by spec/fixtures/slack/workspace.json.
# Profiles decide which tokens exist and what the server allows:
#   :bot_only  - bot token, not Enterprise
#   :bot_admin - bot + admin token, no analytics, no Discovery
#   :full      - bot + admin + Discovery, Enterprise with analytics
class FakeSlack
  include WebMock::API

  TOKENS = { bot: "xoxb-test", admin: "xoxp-test", discovery: "xoxd-test" }.freeze
  BOT_SCOPES = %w[channels:read groups:read channels:history groups:history chat:write chat:write.public
                  reactions:read channels:manage groups:write].freeze
  ADMIN_SCOPES = %w[admin.conversations:read admin.conversations:write admin.analytics:read].freeze

  attr_reader :writes, :calls, :profile, :now
  attr_accessor :bot_scopes, :fail_methods

  def self.env(profile)
    roles = { bot_only: %i[bot], bot_admin: %i[bot admin], full: %i[bot admin discovery] }.fetch(profile)
    roles.to_h { |r| [SlackTidy::Slack::TOKEN_ENV.fetch(r), TOKENS.fetch(r)] }
  end

  def initialize(profile: :full, now: Time.now.utc, workspace: nil)
    @profile = profile
    @now = now
    @data = workspace || JSON.parse(File.read(File.expand_path("../fixtures/slack/workspace.json", __dir__)))
    @writes = []
    @calls = []
    @archived = []
    @bot_scopes = BOT_SCOPES
    @fail_methods = {}
    @channels = @data["channels"]
  end

  def install
    stub_request(:any, %r{\Ahttps://slack\.com/api/}).to_return { |req| respond(req) }
    self
  end

  def channel(id) = @channels.find { |c| c["id"] == id }
  def written(method) = writes.select { |w| w[:method] == method }
  def ts(days_ago) = format("%.6f", now.to_f - (days_ago * 86_400))

  private

  def role_for(req)
    token = req.headers["Authorization"].to_s.delete_prefix("Bearer ")
    TOKENS.key(token)
  end

  def params_for(req)
    return URI.decode_www_form(req.uri.query.to_s).to_h if req.method == :get

    if req.headers["Content-Type"].to_s.include?("json")
      JSON.parse(req.body)
    else
      URI.decode_www_form(req.body.to_s).to_h
    end
  end

  def respond(req)
    method = req.uri.path.delete_prefix("/api/")
    role = role_for(req)
    params = params_for(req)
    @calls << { method: method, role: role, params: params }
    @writes << { method: method, params: params, role: role } if SlackTidy::HTTP.write_method?(method)
    return ok(error: @fail_methods[method]) if @fail_methods[method]

    result = dispatch(method, role, params)
    return result if result.is_a?(Hash) && result.key?(:status)

    json(result)
  end

  def json(body, headers = {})
    { status: 200, body: JSON.generate(body), headers: { "Content-Type" => "application/json" }.merge(headers) }
  end

  def ok(body = {})
    body = body.dup
    body[:ok] = !body.key?(:error)
    json(body)
  end

  def err(code) = { ok: false, error: code }

  def dispatch(method, role, params)
    case method
    when "auth.test" then auth_test(role)
    when "conversations.list" then conversations_list(role, params)
    when "admin.conversations.search" then admin_search(role)
    when "admin.analytics.getFile" then analytics(role, params)
    when "conversations.history" then history(role, params)
    when "conversations.replies" then replies(role, params)
    when "reactions.get" then reactions(role, params)
    when "conversations.members" then members(role, params)
    when "discovery.conversations.list" then discovery_list(role)
    when "discovery.conversations.history" then discovery_history(role, params)
    when "discovery.conversations.info" then discovery_info(role, params)
    when "chat.postMessage" then post_message(role, params)
    when "conversations.archive", "admin.conversations.archive" then archive(role, method, params)
    when "admin.conversations.delete", "admin.conversations.invite" then admin_write(role, params)
    else err("unknown_method")
    end
  end

  def auth_test(role)
    return err("invalid_auth") if role.nil? || role == :discovery

    body = { ok: true }.merge(@data["team"].slice("team_id", "team"))
    body["enterprise_id"] = @data["team"]["enterprise_id"] if @profile == :full
    body.merge!(@data["bot"]) if role == :bot
    body["user_id"] = "U_ADMIN" if role == :admin
    scopes = role == :bot ? @bot_scopes : ADMIN_SCOPES
    json(body, "x-oauth-scopes" => scopes.join(","))
  end

  def channel_hash(c)
    { "id" => c["id"], "name" => c["name"], "is_private" => !c["private"].nil?, "is_archived" => @archived.include?(c["id"]),
      "is_general" => !c["general"].nil?, "is_ext_shared" => !c["shared"].nil?, "is_shared" => !c["shared"].nil?,
      "created" => (now.to_f - (c["created_days_ago"] * 86_400)).to_i, "num_members" => c["members"].size,
      "member_count" => c["members"].size, "is_member" => bot_member?(c), "topic" => { "value" => "" },
      "purpose" => { "value" => "" }, "context_team_id" => "T1", "team_id" => "T1" }
  end

  def bot_member?(c) = c.fetch("bot_member", true)

  def conversations_list(role, params)
    return err("not_authed") unless role == :bot

    rows = @channels.reject { |c| c["private"] && !bot_member?(c) }.map { |c| channel_hash(c) }
    page(rows, "channels", params)
  end

  def admin_search(role)
    return err("not_allowed_token_type") unless role == :admin

    { ok: true, conversations: @channels.map { |c| channel_hash(c) } }
  end

  def page(rows, key, params)
    start = params["cursor"].to_i
    limit = (params["limit"] || 1000).to_i
    slice = rows[start, limit] || []
    meta = start + limit < rows.size ? { "next_cursor" => (start + limit).to_s } : { "next_cursor" => "" }
    { ok: true, key => slice, "response_metadata" => meta }
  end

  def messages_for(c, with_metadata: false)
    msgs = []
    if c["human_days_ago"]
      (c["human_count"] || 1).times { |i| msgs << { "type" => "message", "user" => "U1", "text" => "hi <@U2> see https://example.com/x/y", "ts" => ts(c["human_days_ago"] + (i * 0.001)) } }
    end
    if c["bot_days_ago"]
      (c["bot_count"] || 1).times do |i|
        msgs << { "type" => "message", "subtype" => "bot_message", "bot_id" => "B_OTHER",
                  "username" => c["bot_name"] || "some-bot", "text" => "build ok", "ts" => ts(c["bot_days_ago"] + (i * 0.001)) }
      end
    end
    if c["join_days_ago"]
      msgs << { "type" => "message", "subtype" => "channel_join", "user" => "U9",
                "ts" => ts(c["join_days_ago"]) }
    end
    msgs << warning_message(c, with_metadata) if c["warning"]
    msgs.sort_by { |m| -m["ts"].to_f }
  end

  def warning_message(c, with_metadata)
    w = c["warning"]
    msg = { "type" => "message", "user" => "U_TIDY", "bot_id" => "B_TIDY", "text" => "This channel has had no activity ‹slack-tidy:warning:v1›",
            "ts" => ts(w["days_ago"]), "thread_ts" => ts(w["days_ago"]), "reply_count" => (w["replies"] || []).size }
    return msg unless with_metadata

    warned_at = now - (w["days_ago"] * 86_400)
    msg.merge("metadata" => { "event_type" => "slack_tidy_archive_warning",
                              "event_payload" => { "version" => 1, "warned_at" => warned_at.iso8601,
                                                   "archive_after" => (warned_at + (7 * 86_400)).iso8601,
                                                   "rule" => "inactive", "run_id" => "run-old" } })
  end

  def readable_by_bot?(c) = bot_member?(c)

  def history(role, params)
    return err("not_authed") unless role == :bot

    c = channel(params["channel"])
    return err("channel_not_found") unless c
    return err("not_in_channel") unless readable_by_bot?(c)

    msgs = messages_for(c, with_metadata: params["include_all_metadata"].to_s == "true")
    msgs = msgs.select { |m| m["ts"].to_f > params["oldest"].to_f } if params["oldest"]
    msgs = msgs.select { |m| m["ts"].to_f < params["latest"].to_f } if params["latest"]
    page(msgs, "messages", params)
  end

  def replies(role, params)
    return err("not_authed") unless role == :bot

    c = channel(params["channel"])
    return err("channel_not_found") unless c
    return err("not_in_channel") unless readable_by_bot?(c)

    parent = messages_for(c, with_metadata: true).find { |m| m["ts"] == params["ts"] }
    return err("thread_not_found") unless parent

    replies = (c.dig("warning", "replies") || []).each_with_index.map do |u, i|
      { "type" => "message", "user" => u, "text" => "keep", "ts" => ts(c["warning"]["days_ago"] - 0.1 - (i * 0.01)),
        "thread_ts" => parent["ts"] }
    end
    { ok: true, messages: [parent] + replies, "response_metadata" => { "next_cursor" => "" } }
  end

  def reactions(role, params)
    return err("missing_scope") unless role == :bot && @bot_scopes.include?("reactions:read")

    c = channel(params["channel"])
    return err("channel_not_found") unless c
    return err("not_in_channel") unless readable_by_bot?(c)

    users = c.dig("warning", "reactions") || []
    reactions = users.empty? ? [] : [{ "name" => "thumbsup", "users" => users, "count" => users.size }]
    { ok: true, message: { "ts" => params["timestamp"], "reactions" => reactions } }
  end

  def members(role, params)
    return err("not_authed") unless role == :bot

    c = channel(params["channel"])
    return err("channel_not_found") unless c
    return err("not_in_channel") if c["private"] && !bot_member?(c)

    page(c["members"], "members", params)
  end

  def analytics(role, params)
    return err("not_allowed_token_type") unless role == :admin
    return err("not_an_enterprise") unless @profile == :full
    return { ok: true } if params["metadata_only"].to_s == "true"

    date = params["date"]
    rows = @channels.reject { |c| c["private"] }.map { |c| analytics_row(c, date) }
    gz = StringIO.new
    writer = Zlib::GzipWriter.new(gz)
    writer.write(rows.map { |r| JSON.generate(r) }.join("\n"))
    writer.close
    { status: 200, body: gz.string, headers: { "Content-Type" => "application/gzip" } }
  end

  def day_of(days_ago) = (now - (days_ago * 86_400)).strftime("%Y-%m-%d")

  def analytics_row(c, date)
    human = c["human_days_ago"] && day_of(c["human_days_ago"]) == date ? c["human_count"] || 1 : 0
    bot = c["bot_days_ago"] && day_of(c["bot_days_ago"]) == date ? c["bot_count"] || 1 : 0
    latest = [c["human_days_ago"], c["bot_days_ago"]].compact.min
    last_active = latest && day_of(latest) <= date ? day_of(latest) : nil
    { "channel_id" => c["id"], "date_last_active" => last_active, "messages_posted_count" => human + bot,
      "messages_posted_by_members_count" => human, "date" => date }
  end

  def discovery_list(role)
    return err("not_authed") unless role == :discovery && @profile == :full

    { ok: true, channels: @channels.map { |c| channel_hash(c) }, "response_metadata" => { "next_cursor" => "" } }
  end

  def discovery_history(role, params)
    return err("not_authed") unless role == :discovery && @profile == :full

    c = channel(params["channel"])
    return err("channel_not_found") unless c

    page(messages_for(c, with_metadata: true), "messages", params)
  end

  def discovery_info(role, params)
    return err("not_authed") unless role == :discovery && @profile == :full

    c = channel(params["channel"])
    c ? { ok: true, members: c["members"] } : err("channel_not_found")
  end

  def post_message(role, params)
    return err("not_authed") unless role == :bot
    return err("channel_not_found") if channel(params["channel"]).nil?

    { ok: true, ts: ts(0), channel: params["channel"] }
  end

  def archive(role, method, params)
    admin = method.start_with?("admin.")
    return err("not_allowed_token_type") if admin && role != :admin
    return err("not_authed") if !admin && role != :bot

    id = params["channel_id"] || params["channel"]
    c = channel(id)
    return err("channel_not_found") unless c
    return err("not_in_channel") if !admin && !bot_member?(c)
    return err("already_archived") if @archived.include?(id)

    @archived << id
    { ok: true }
  end

  def admin_write(role, params)
    return err("not_allowed_token_type") unless role == :admin

    channel(params["channel_id"]) ? { ok: true } : err("channel_not_found")
  end
end
