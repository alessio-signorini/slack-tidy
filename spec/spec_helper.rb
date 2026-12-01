# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))
require "slack_tidy"
require "webmock/rspec"
require "tmpdir"
require "stringio"

require_relative "support/fake_slack"
require_relative "support/helpers"
require_relative "support/fake_llm"

WebMock.disable_net_connect!

RSpec.configure do |config|
  config.expect_with(:rspec) { |c| c.syntax = :expect }
  config.mock_with(:rspec) { |m| m.verify_partial_doubles = true }
  config.disable_monkey_patching!
  config.order = :random
  config.include Helpers
end
