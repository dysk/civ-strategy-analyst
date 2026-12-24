# Thin adapter over RubyLLM so the services depend on a small, injectable
# interface instead of RubyLLM::Chat's full API.
class LlmClient
  class Error < StandardError; end

  Response = Struct.new(:content, :input_tokens, :output_tokens, :cost_usd, keyword_init: true)

  # Anthropic's names for a whole answer, then the OpenAI-compatible one.
  FINISHED = %w[end_turn stop_sequence stop].freeze

  def initialize(chat: RubyLLM.method(:chat))
    @chat = chat
  end

  def call(model:, system_prompt:, input:)
    message = @chat.call(model: model).with_instructions(system_prompt).ask(input)
    ensure_finished(message)
    cost = message.cost(model: model)

    Response.new(
      content: message.content,
      input_tokens: message.tokens&.input,
      output_tokens: message.tokens&.output,
      cost_usd: cost&.total
    )
  end

  private

  # A cut or refused answer still arrives as a 200, and RubyLLM passes it on
  # without a word.
  def ensure_finished(message)
    reason = stop_reason(message.raw.body)
    return if reason.nil? || FINISHED.include?(reason)

    raise Error, "The model did not finish its answer (#{reason}) after #{message.output_tokens} output tokens."
  end

  def stop_reason(body)
    body["stop_reason"] || body.dig("choices", 0, "finish_reason")
  end
end
