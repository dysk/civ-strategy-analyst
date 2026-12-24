require "test_helper"

# RubyLLM's own defaults suit short chats. A report is one long answer, sent
# whole, and every attempt at it is paid for.
class LlmRequestConfigTest < ActiveSupport::TestCase
  # An answer that hits its output limit still has to arrive. 128,000 tokens
  # at 80 a second is just under 27 minutes.
  test "waits long enough for the longest answer the default model can give" do
    longest = RubyLLM.models.find(RubyLLM.config.default_model).max_output_tokens

    assert_operator RubyLLM.config.request_timeout, :>=, longest / 80
  end

  # A timeout or a dropped connection can come after the answer was generated
  # and billed, so asking again is the reader's decision.
  test "never repeats a request on its own" do
    assert_equal 0, RubyLLM.config.max_retries
  end
end
