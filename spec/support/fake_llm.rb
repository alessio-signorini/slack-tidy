# frozen_string_literal: true

# An LLM client returning canned replies. Exercises the real retry and validation in LLM::Client.
class FakeLLM < SlackTidy::LLM::Client
  attr_reader :requests

  # replies: an Array of strings returned in order, or a callable receiving (tier:, user:) and returning a string.
  def initialize(replies = [], &block)
    super()
    @replies = replies
    @block = block
    @requests = []
  end

  def provider = "fake"
  def models = { fast: "fake-fast", smart: "fake-smart" }

  def request(tier:, system:, messages:, max_tokens:)
    @requests << { tier: tier, system: system, messages: messages, max_tokens: max_tokens }
    text = @block ? @block.call(tier: tier, user: messages.first[:content], messages: messages) : @replies.shift
    [text.is_a?(String) ? text : JSON.generate(text), { input_tokens: 100, output_tokens: 20 }]
  end
end
