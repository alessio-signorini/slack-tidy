# frozen_string_literal: true

RSpec.describe SlackTidy::Redactor do
  it "masks sensitive headers only" do
    headers = described_class.headers("Authorization" => "Bearer x", "X-Api-Key" => "k",
                                      "X-Amz-Signature" => "s", "User-Agent" => "ua")
    expect(headers).to eq("Authorization" => "[REDACTED]", "X-Api-Key" => "[REDACTED]",
                          "X-Amz-Signature" => "[REDACTED]", "User-Agent" => "ua")
  end

  it "masks tokens in free text" do
    masked = described_class.text("tok xoxb-123-abc and sk-ant-abc_1 and Bearer abc.def")
    expect(masked).not_to match(/xoxb|sk-ant|abc\.def/)
  end

  it "masks token query values in URLs" do
    url = described_class.url("https://slack.com/api/x?token=xoxp-1&limit=5")
    expect(url).to include("limit=5").and include("token=[REDACTED]")
  end

  it "masks proxy passwords but keeps the user" do
    expect(described_class.proxy("http://bob:secret@proxy:3128")).to eq("http://bob:***@proxy:3128")
  end
end
