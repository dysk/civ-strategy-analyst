require "test_helper"

class ImageClientTest < ActiveSupport::TestCase
  FakeResponse = Struct.new(:code, :body)

  # Stands in for the HTTP POST, recording what the client sent.
  class FakePost
    attr_reader :uri, :body, :headers

    def initialize(response)
      @response = response
    end

    def call(uri, body, headers)
      @uri, @body, @headers = uri, body, headers
      @response
    end
  end

  test "returns the decoded bytes of the image" do
    post = FakePost.new(success_with(image: "JPEG BYTES"))

    assert_equal "JPEG BYTES", client(post).call(prompt: "a fleet of triremes")
  end

  # A chronicle is drawn once in months, so the better model is worth its price.
  test "posts to Lucid Origin under the account unless told otherwise" do
    post = FakePost.new(success_with(image: "JPEG BYTES"))
    client(post).call(prompt: "a fleet of triremes")

    assert_equal "https://api.cloudflare.com/client/v4/accounts/acc-123/ai/run/@cf/leonardo/lucid-origin", post.uri.to_s
  end

  test "authorizes with the api token" do
    post = FakePost.new(success_with(image: "JPEG BYTES"))
    client(post).call(prompt: "a fleet of triremes")

    assert_equal "Bearer secret-token", post.headers["Authorization"]
  end

  test "sends the prompt and the number of steps as JSON" do
    post = FakePost.new(success_with(image: "JPEG BYTES"))
    client(post).call(prompt: "a fleet of triremes")

    assert_equal({ "prompt" => "a fleet of triremes", "steps" => 20 }, JSON.parse(post.body))
  end

  test "raises with Cloudflare's message when the call fails" do
    failure = { success: false, errors: [ { code: 10000, message: "Authentication error" } ] }
    post = FakePost.new(FakeResponse.new("401", failure.to_json))

    error = assert_raises(ImageClient::Error) { client(post).call(prompt: "a fleet of triremes") }
    assert_includes error.message, "Authentication error"
  end

  test "raises with the status when the failure carries no JSON" do
    post = FakePost.new(FakeResponse.new("502", "<html>Bad gateway</html>"))

    error = assert_raises(ImageClient::Error) { client(post).call(prompt: "a fleet of triremes") }
    assert_includes error.message, "502"
  end

  test "posts to the model it was given" do
    post = FakePost.new(success_with(image: "JPEG BYTES"))
    client(post, model: "@cf/black-forest-labs/flux-1-schnell").call(prompt: "a fleet of triremes")

    assert_equal "https://api.cloudflare.com/client/v4/accounts/acc-123/ai/run/@cf/black-forest-labs/flux-1-schnell",
                 post.uri.to_s
  end

  # FLUX.1 schnell is distilled to draw in four steps; Lucid Origin needs more.
  test "sends the number of steps that suits the model" do
    post = FakePost.new(success_with(image: "JPEG BYTES"))
    client(post, model: "@cf/black-forest-labs/flux-1-schnell").call(prompt: "a fleet of triremes")

    assert_equal({ "prompt" => "a fleet of triremes", "steps" => 4 }, JSON.parse(post.body))
  end

  test "refuses a model it has no settings for" do
    assert_raises(ArgumentError) { client(FakePost.new(nil), model: "@cf/unknown/model") }
  end

  private

  def client(post, **options)
    ImageClient.new(account_id: "acc-123", api_token: "secret-token", post: post, **options)
  end

  def success_with(image:)
    FakeResponse.new("200", { success: true, result: { image: Base64.strict_encode64(image) } }.to_json)
  end
end
