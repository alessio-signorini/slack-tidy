# frozen_string_literal: true

RSpec.describe SlackTidy::Slack::Client do
  let(:logger) { SlackTidy::Logger.new(io: StringIO.new, level: :quiet) }
  let(:config) { SlackTidy::Config.load(env: { "SLACK_TIDY_HTTP_MAX_ATTEMPTS" => "1" }) }

  def client(env) = described_class.new(env: env, config: config, logger: logger)

  it "detects roles from tokens" do
    expect(client("SLACK_BOT_TOKEN" => "x", "SLACK_DISCOVERY_TOKEN" => "y").roles).to eq(%i[bot discovery])
  end

  it "takes roles from SLACK_TOKEN_ROLES when credentials come via proxy" do
    env = { "SLACK_CREDENTIALS_VIA_PROXY" => "true", "SLACK_TOKEN_ROLES" => "bot, admin" }
    expect(client(env).roles).to eq(%i[bot admin])
    expect(client("SLACK_CREDENTIALS_VIA_PROXY" => "true").roles).to eq(%i[bot admin discovery])
  end

  it "sends no Authorization header but a role header via proxy" do
    stub = stub_request(:get, "https://slack.com/api/auth.test").to_return(body: '{"ok":true}')
    client("SLACK_CREDENTIALS_VIA_PROXY" => "true").call("auth.test", role: :admin)
    expect(stub.with { |r| !r.headers.key?("Authorization") && r.headers["X-Slack-Tidy-Token-Role"] == "admin" })
      .to have_been_requested
  end

  it "follows cursors across pages" do
    stub_request(:get, "https://slack.com/api/conversations.list").with(query: hash_excluding("cursor"))
                                                                  .to_return(body: '{"ok":true,"channels":[{"id":"A"}],"response_metadata":{"next_cursor":"n1"}}')
    stub_request(:get, "https://slack.com/api/conversations.list").with(query: hash_including("cursor" => "n1"))
                                                                  .to_return(body: '{"ok":true,"channels":[{"id":"B"}],"response_metadata":{"next_cursor":""}}')
    items = client("SLACK_BOT_TOKEN" => "t").paginate("conversations.list", role: :bot, key: "channels")
    expect(items.map { |c| c["id"] }).to eq(%w[A B])
  end

  it "raises ApiError with the Slack error code" do
    stub_request(:get,
                 "https://slack.com/api/conversations.list").to_return(body: '{"ok":false,"error":"missing_scope"}')
    expect { client("SLACK_BOT_TOKEN" => "t").call("conversations.list", role: :bot) }
      .to raise_error(SlackTidy::Slack::ApiError) { |e| expect(e).to be_unavailable }
  end

  it "reports a missing token role as unavailable" do
    expect { client({}).call("auth.test", role: :bot) }.to raise_error(SlackTidy::Slack::ApiError, /missing_token/)
  end

  it "wraps network failures in one line with a hint" do
    stub_request(:get, "https://slack.com/api/auth.test").to_timeout
    expect { client("SLACK_BOT_TOKEN" => "t").call("auth.test", role: :bot) }
      .to raise_error(SlackTidy::Error, /Cannot reach Slack/)
  end
end
