# Thin adapter over the Cloudflare Workers AI text-to-image REST call, so the
# services depend on one method that turns a prompt into image bytes.
class ImageClient
  class Error < StandardError; end

  # A chronicle is drawn once in months, so the better model is worth its price.
  DEFAULT_MODEL = "@cf/leonardo/lucid-origin"

  # What each model is sent beside the prompt. Lucid Origin documents no
  # default step count; FLUX.1 schnell is distilled to draw in four.
  MODELS = {
    DEFAULT_MODEL => { steps: 20 },
    "@cf/black-forest-labs/flux-1-schnell" => { steps: 4 }
  }.freeze

  def initialize(model: DEFAULT_MODEL, account_id: ENV.fetch("CLOUDFLARE_ACCOUNT_ID"),
                 api_token: ENV.fetch("CLOUDFLARE_API_TOKEN"), post: Net::HTTP.method(:post))
    @settings = MODELS.fetch(model) { raise ArgumentError, "Unknown image model #{model.inspect}" }
    @model = model
    @account_id = account_id
    @api_token = api_token
    @post = post
  end

  def call(prompt:)
    response = @post.call(uri, { prompt: prompt, **@settings }.to_json, headers)
    raise Error, failure_message(response) unless response.code.start_with?("2")

    Base64.decode64(JSON.parse(response.body).dig("result", "image"))
  end

  private

  def uri = URI("https://api.cloudflare.com/client/v4/accounts/#{@account_id}/ai/run/#{@model}")

  def headers = { "Authorization" => "Bearer #{@api_token}", "Content-Type" => "application/json" }

  def failure_message(response)
    messages = JSON.parse(response.body).fetch("errors", []).map { |error| error["message"] }
    "Workers AI answered #{response.code}: #{messages.join("; ")}"
  rescue JSON::ParserError
    "Workers AI answered #{response.code}"
  end
end
