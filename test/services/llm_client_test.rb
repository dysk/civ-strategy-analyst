require "test_helper"

class LlmClientTest < ActiveSupport::TestCase
  FakeResponse = Struct.new(:body)

  # Stands in for RubyLLM's chat, answering with a message built the way the
  # library builds one, the provider's own response under `raw`.
  class FakeChat
    attr_reader :model, :instructions, :input

    def initialize(content:, body:)
      @message = RubyLLM::Message.new(role: :assistant, content: content, input_tokens: 1200, output_tokens: 340,
                                      raw: FakeResponse.new(body))
    end

    def call(model:)
      @model = model
      self
    end

    def with_instructions(instructions)
      @instructions = instructions
      self
    end

    def ask(input)
      @input = input
      @message
    end
  end

  test "returns the text and the tokens of a finished answer" do
    response = ask(FakeChat.new(content: "## Final Standings", body: { "stop_reason" => "end_turn" }))

    assert_equal [ "## Final Standings", 1200, 340 ], response.to_h.values_at(:content, :input_tokens, :output_tokens)
  end

  test "sends the model, the prompt and the input" do
    chat = FakeChat.new(content: "report", body: { "stop_reason" => "end_turn" })
    ask(chat)

    assert_equal [ "claude-opus-5-5", "prompt", "digest" ], [ chat.model, chat.instructions, chat.input ]
  end

  # The provider answers 200 for a cut or refused answer, so only the stop
  # reason tells it from a whole one.
  test "raises when the answer was cut at the output limit, naming the tokens spent" do
    error = assert_raises(LlmClient::Error) do
      ask(FakeChat.new(content: "## Final Stand", body: { "stop_reason" => "max_tokens" }))
    end

    assert_match(/max_tokens/, error.message)
    assert_match(/340 output tokens/, error.message)
  end

  test "raises when the model refused, even without a word of text" do
    error = assert_raises(LlmClient::Error) do
      ask(FakeChat.new(content: "", body: { "stop_reason" => "refusal" }))
    end

    assert_match(/refusal/, error.message)
  end

  test "raises when an OpenAI-compatible server cut the answer" do
    error = assert_raises(LlmClient::Error) do
      ask(FakeChat.new(content: "## Final Stand", body: { "choices" => [ { "finish_reason" => "length" } ] }))
    end

    assert_match(/length/, error.message)
  end

  test "accepts a finished answer from an OpenAI-compatible server" do
    response = ask(FakeChat.new(content: "report", body: { "choices" => [ { "finish_reason" => "stop" } ] }))

    assert_equal "report", response.content
  end

  private

  def ask(chat)
    LlmClient.new(chat: chat).call(model: "claude-opus-5-5", system_prompt: "prompt", input: "digest")
  end
end
