# frozen_string_literal: true

RSpec.describe SlackTidy::HTTP do
  describe SlackTidy::HTTP::Proxy do
    let(:env) { { "HTTPS_PROXY" => "http://p:3128", "HTTP_PROXY" => "http://q:3128" } }

    it "uses HTTPS_PROXY for https and HTTP_PROXY for http" do
      expect(described_class.for("https://slack.com", env: env)).to eq("http://p:3128")
      expect(described_class.for("http://example.com", env: env)).to eq("http://q:3128")
    end

    it "accepts lowercase variables" do
      expect(described_class.for("https://slack.com", env: { "https_proxy" => "http://l:1" })).to eq("http://l:1")
    end

    it "honors NO_PROXY hosts, suffixes, ports and CIDRs" do
      no_proxy = "localhost,.corp.example,api.test:8443,10.0.0.0/8"
      e = env.merge("NO_PROXY" => no_proxy)
      expect(described_class.for("https://localhost", env: e)).to be_nil
      expect(described_class.for("https://a.corp.example", env: e)).to be_nil
      expect(described_class.for("https://api.test:8443", env: e)).to be_nil
      expect(described_class.for("https://10.1.2.3", env: e)).to be_nil
      expect(described_class.for("https://api.test", env: e)).to eq("http://p:3128")
      expect(described_class.for("https://notcorp.example", env: e)).to eq("http://p:3128")
    end

    it "lets a service override win and none disable" do
      expect(described_class.for("https://slack.com", service: :slack,
                                                      env: env.merge("SLACK_PROXY" => "http://s:1"))).to eq("http://s:1")
      expect(described_class.for("https://slack.com", service: :slack,
                                                      env: env.merge("SLACK_PROXY" => "none"))).to be_nil
    end

    it "prefers SLACK_TIDY_CA_BUNDLE over SSL_CERT_FILE" do
      Dir.mktmpdir do |dir|
        a = File.join(dir, "a.pem")
        b = File.join(dir, "b.pem")
        FileUtils.touch([a, b])
        expect(described_class.ca_bundle("SLACK_TIDY_CA_BUNDLE" => a, "SSL_CERT_FILE" => b)).to eq(a)
      end
    end

    it "masks credentials for display" do
      expect(described_class.display("https://slack.com", service: :slack,
                                                          env: { "SLACK_PROXY" => "http://u:pw@h:1" })).to eq("http://u:***@h:1")
    end
  end

  describe ".connection" do
    it "sends the user agent and the token role header when credentials come via proxy" do
      stub = stub_request(:get, "https://slack.com/api/auth.test")
             .with(headers: { "User-Agent" => "slack-tidy/#{SlackTidy::VERSION}", "X-Slack-Tidy-Token-Role" => "bot" })
             .to_return(body: "{}")
      conn = described_class.connection("https://slack.com", service: :slack, role: :bot,
                                                             env: { "SLACK_CREDENTIALS_VIA_PROXY" => "true" })
      conn.get("/api/auth.test")
      expect(stub).to have_been_requested
    end

    it "omits the role header otherwise" do
      stub_request(:get, "https://slack.com/api/auth.test").to_return(body: "{}")
      conn = described_class.connection("https://slack.com", service: :slack, role: :bot, env: {})
      conn.get("/api/auth.test")
      expect(WebMock).to(have_requested(:get, "https://slack.com/api/auth.test")
        .with { |req| !req.headers.key?("X-Slack-Tidy-Token-Role") })
    end

    it "retries on 503 and then succeeds" do
      stub_request(:get, "https://slack.com/api/auth.test")
        .to_return({ status: 503, headers: { "Retry-After" => "0" } }, { status: 200, body: "{}" })
      conn = described_class.connection("https://slack.com", env: {})
      expect(conn.get("/api/auth.test").status).to eq(200)
    end

    it "retries Slack writes on 429 but not after a 5xx, so nothing is posted twice" do
      stub_request(:post, "https://slack.com/api/chat.postMessage").to_return({ status: 503 }, { status: 200, body: "{}" })
      conn = described_class.connection("https://slack.com", env: {})
      expect(conn.post("/api/chat.postMessage").status).to eq(503)
      expect(WebMock).to have_requested(:post, "https://slack.com/api/chat.postMessage").once
      WebMock.reset!
      stub_request(:post, "https://slack.com/api/chat.postMessage").to_return({ status: 429, headers: { "Retry-After" => "0" } }, { status: 200, body: "{}" })
      expect(conn.post("/api/chat.postMessage").status).to eq(200)
    end

    it "retries read-only POST calls on 5xx" do
      stub_request(:post, "https://slack.com/api/admin.conversations.search").to_return({ status: 502 }, { status: 200, body: "{}" })
      conn = described_class.connection("https://slack.com", env: {})
      expect(conn.post("/api/admin.conversations.search").status).to eq(200)
    end

    it "blocks Slack writes in dry-run mode before any request" do
      conn = described_class.connection("https://slack.com", service: :slack, dry_run: true, env: {})
      %w[chat.postMessage admin.conversations.archive conversations.archive admin.conversations.delete
         something.unknown].each do |method|
        expect { conn.post("/api/#{method}") }.to raise_error(SlackTidy::DryRunViolation)
      end
      expect(WebMock).not_to have_requested(:any, /slack\.com/)
    end

    it "still allows Slack reads and non-Slack posts in dry-run mode" do
      stub_request(:post, "https://slack.com/api/conversations.list").to_return(body: "{}")
      stub_request(:post, "https://api.anthropic.com/v1/messages").to_return(body: "{}")
      slack = described_class.connection("https://slack.com", dry_run: true, env: {})
      llm = described_class.connection("https://api.anthropic.com", dry_run: true, env: {})
      expect(slack.post("/api/conversations.list").status).to eq(200)
      expect(llm.post("/v1/messages").status).to eq(200)
    end

    it "never logs headers, tokens or bodies by default" do
      io = StringIO.new
      logger = SlackTidy::Logger.new(io: io, level: :debug, color: false)
      stub_request(:post, "https://slack.com/api/auth.test?token=xoxp-secret").to_return(body: "BODYSECRET")
      conn = described_class.connection("https://slack.com", logger: logger, env: {},
                                                             headers: { "Authorization" => "Bearer xoxb-secret" })
      conn.post("/api/auth.test?token=xoxp-secret", "REQSECRET")
      expect(io.string).to include("slack.com/api/auth.test -> 200")
      expect(io.string).not_to match(/secret|SECRET|Bearer/)
    end
  end
end
