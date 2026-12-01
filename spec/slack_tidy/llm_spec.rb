# frozen_string_literal: true

RSpec.describe SlackTidy::LLM do
  let(:config) { SlackTidy::Config.load(env: {}) }
  let(:logger) { SlackTidy::Logger.new(io: StringIO.new, level: :quiet) }
  let(:schema) { { type: :object, required: [:ok], properties: { ok: { type: :boolean } } } }

  describe SlackTidy::LLM::Schema do
    let(:profile) do
      { type: :object, required: %i[summary tags audience],
        properties: { summary: { type: :string }, tags: { type: :array, items: { type: :string }, max_items: 2 },
                      audience: { type: :string, enum: %w[team social] }, score: { type: :number, min: 0, max: 1 },
                      note: { type: :string, nullable: true } } }
    end

    it "accepts valid data, including nullable fields" do
      expect(described_class.validate({ "summary" => "s", "tags" => %w[a], "audience" => "team", "note" => nil }, profile)).to be_empty
    end

    it "reports missing keys, wrong types, enums, bounds and array sizes" do
      errors = described_class.validate({ "summary" => 1, "tags" => %w[a b c], "audience" => "x", "score" => 3 }, profile)
      expect(errors).to include(a_string_matching(/summary must be a string/), a_string_matching(/more than 2 items/),
                                a_string_matching(/one of team, social/), a_string_matching(/score must be <= 1/))
      expect(described_class.validate({}, profile)).to include("$.summary is required")
    end
  end

  describe "complete_json" do
    it "returns validated JSON, tolerating code fences, and counts usage" do
      client = FakeLLM.new(["```json\n{\"ok\": true}\n```"])
      expect(client.complete_json(tier: :fast, system: "s", user: "u", schema: schema, max_tokens: 10)).to eq("ok" => true)
      expect(client.usage.to_h).to include(input_tokens: 100, output_tokens: 20, calls: 1)
    end

    it "retries once, telling the model what was wrong" do
      client = FakeLLM.new(['{"ok": "yes"}', '{"ok": true}'])
      expect(client.complete_json(tier: :smart, system: "s", user: "u", schema: schema, max_tokens: 10)).to eq("ok" => true)
      expect(client.requests.last[:messages].last[:content]).to include("$.ok must be a boolean")
    end

    it "raises after a second invalid reply" do
      client = FakeLLM.new(["nonsense", '{"ok": 5}'])
      expect { client.complete_json(tier: :fast, system: "s", user: "u", schema: schema, max_tokens: 10) }
        .to raise_error(SlackTidy::LLM::InvalidResponse, /failed validation twice/)
    end

    it "is unavailable for the null client" do
      expect { SlackTidy::LLM::NullClient.new.complete_json }.to raise_error(SlackTidy::LLM::Unavailable)
    end
  end

  describe ".provider_name" do
    it "follows the selection order" do
      expect(described_class.provider_name({})).to eq("none")
      expect(described_class.provider_name("ANTHROPIC_API_KEY" => "k")).to eq("anthropic")
      expect(described_class.provider_name("ANTHROPIC_CREDENTIALS_VIA_PROXY" => "true")).to eq("anthropic")
      expect(described_class.provider_name("BEDROCK_REGION" => "us-east-1", "ANTHROPIC_API_KEY" => "k")).to eq("bedrock")
    end

    it "lets SLACK_TIDY_LLM_PROVIDER force a provider and rejects unknown ones" do
      env = { "SLACK_TIDY_LLM_PROVIDER" => "none", "BEDROCK_REGION" => "us-east-1" }
      expect(described_class.provider_name(env)).to eq("none")
      expect { described_class.provider_name("SLACK_TIDY_LLM_PROVIDER" => "x") }.to raise_error(SlackTidy::ConfigError)
    end
  end

  describe ".status" do
    it "is missing without a provider and an error when Bedrock models are not set" do
      expect(described_class.status({}, config)[:status]).to eq(:missing)
      status = described_class.status({ "BEDROCK_REGION" => "us-east-1" }, config)
      expect(status).to include(status: :error)
      expect(status[:reason]).to include("model IDs")
    end

    it "is available with models shown" do
      env = { "BEDROCK_REGION" => "us-east-1", "BEDROCK_MODEL_FAST" => "m1", "BEDROCK_MODEL_SMART" => "m2" }
      expect(described_class.status(env, config)).to include(status: :available, detail: { provider: "bedrock", models: { fast: "m1", smart: "m2" } })
    end
  end

  describe SlackTidy::LLM::AnthropicClient do
    let(:reply) { { content: [{ type: "text", text: '{"ok": true}' }], usage: { input_tokens: 7, output_tokens: 3 } }.to_json }

    def client(env) = described_class.new(env: env, config: config, logger: logger)

    it "calls /v1/messages with the key, version and default models" do
      stub = stub_request(:post, "https://api.anthropic.com/v1/messages")
             .with(headers: { "x-api-key" => "k", "anthropic-version" => "2023-06-01" }) { |r| JSON.parse(r.body)["model"] == "claude-haiku-5-5" }
             .to_return(body: reply)
      c = client("ANTHROPIC_API_KEY" => "k")
      expect(c.complete_json(tier: :fast, system: "s", user: "u", schema: schema, max_tokens: 5)).to eq("ok" => true)
      expect(stub).to have_been_requested
      expect(c.usage.input_tokens).to eq(7)
    end

    it "sends no key via proxy and honors ANTHROPIC_BASE_URL and model overrides" do
      stub = stub_request(:post, "https://llm-proxy.test/v1/messages")
             .with { |r| !r.headers.key?("X-Api-Key") && JSON.parse(r.body)["model"] == "my-smart" }.to_return(body: reply)
      env = { "ANTHROPIC_CREDENTIALS_VIA_PROXY" => "true", "ANTHROPIC_BASE_URL" => "https://llm-proxy.test", "ANTHROPIC_MODEL_SMART" => "my-smart" }
      client(env).complete_json(tier: :smart, system: "s", user: "u", schema: schema, max_tokens: 5)
      expect(stub).to have_been_requested
    end

    it "turns HTTP errors into one-line errors without leaking the key" do
      stub_request(:post, "https://api.anthropic.com/v1/messages").to_return(status: 401, body: { error: { message: "bad key sk-ant-secret" } }.to_json)
      expect { client("ANTHROPIC_API_KEY" => "sk-ant-secret").complete_json(tier: :fast, system: "s", user: "u", schema: schema, max_tokens: 5) }
        .to raise_error(SlackTidy::LLM::Error) { |e| expect(e.message).to include("401").and not_include("sk-ant-secret") }
    end
  end

  describe SlackTidy::LLM::BedrockClient do
    let(:reply) { { content: [{ type: "text", text: '{"ok": true}' }], usage: { input_tokens: 1, output_tokens: 1 } }.to_json }
    let(:env) do
      { "BEDROCK_REGION" => "us-east-1", "BEDROCK_MODEL_FAST" => "arn:aws:bedrock:us-east-1:1:inference-profile/us.m1", "BEDROCK_MODEL_SMART" => "m2" }
    end
    let(:creds) { Aws::Credentials.new("AKIAEXAMPLEEXAMPLE1", "secret") }

    def client(env, **) = described_class.new(env: env, config: config, logger: logger, **)

    it "signs the request with SigV4 and uses the Anthropic body with the bedrock version" do
      stub = stub_request(:post, %r{\Ahttps://bedrock-runtime\.us-east-1\.amazonaws\.com/model/arn:aws:bedrock:us-east-1:1:inference-profile%2Fus\.m1/invoke\z})
             .with(headers: { "Authorization" => /\AAWS4-HMAC-SHA256 Credential=AKIAEXAMPLEEXAMPLE1/, "X-Amz-Date" => /./ }) do |r|
        JSON.parse(r.body).values_at("anthropic_version", "max_tokens") == ["bedrock-2023-05-31", 5]
      end.to_return(body: reply)
      client(env, credentials: creds).complete_json(tier: :fast, system: "s", user: "u", schema: schema, max_tokens: 5)
      expect(stub).to have_been_requested
    end

    it "sends unsigned requests with BEDROCK_AUTH=proxy and honors BEDROCK_ENDPOINT" do
      stub = stub_request(:post, "https://bedrock-proxy.test/model/m2/invoke").with { |r| !r.headers.key?("Authorization") }.to_return(body: reply)
      env2 = env.merge("BEDROCK_AUTH" => "proxy", "BEDROCK_ENDPOINT" => "https://bedrock-proxy.test")
      client(env2).complete_json(tier: :smart, system: "s", user: "u", schema: schema, max_tokens: 5)
      expect(stub).to have_been_requested
    end

    it "fails clearly when a model ID is missing" do
      expect { client(env.merge("BEDROCK_MODEL_FAST" => ""), credentials: creds).complete_json(tier: :fast, system: "s", user: "u", schema: schema, max_tokens: 5) }
        .to raise_error(SlackTidy::Error, /BEDROCK_MODEL_FAST/)
    end
  end
end
