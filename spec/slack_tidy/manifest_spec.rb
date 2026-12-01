# frozen_string_literal: true

require "yaml"

RSpec.describe "slack-app-manifest.yml" do
  let(:manifest) { YAML.safe_load_file(File.expand_path("../../slack-app-manifest.yml", __dir__)) }

  it "requests the scopes the capability checks expect and nothing inbound" do
    scopes = manifest.dig("oauth_config", "scopes")
    expect(scopes["bot"]).to match_array(SlackTidy::Capabilities::BOT_SCOPES)
    expect(scopes["user"]).to match_array(SlackTidy::Capabilities::ADMIN_SCOPES)
    expect(manifest).not_to have_key("event_subscriptions")
    expect(manifest["settings"]).to include("org_deploy_enabled" => true, "socket_mode_enabled" => false)
    expect(manifest["settings"]).not_to have_key("interactivity")
  end
end
