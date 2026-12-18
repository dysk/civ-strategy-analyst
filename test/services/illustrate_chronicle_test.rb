require "test_helper"
require "tmpdir"

class IllustrateChronicleTest < ActiveSupport::TestCase
  # Answers every prompt with its own text as the image, and fails the
  # prompts that mention one of the given scenes.
  class FakeImageClient
    attr_reader :prompts

    def initialize(failing: [])
      @failing = failing
      @prompts = []
    end

    def call(prompt:)
      @prompts << prompt
      raise ImageClient::Error, "Workers AI answered 500" if @failing.any? { |scene| prompt.include?(scene) }

      "image of #{prompt}"
    end
  end

  CONTENT = <<~TEXT
    The fleets of Carthage left harbour in the spring.

    [[illustration era=ERA_CLASSICAL: a fleet of triremes leaving harbour]]

    A generation later the cathedral was finished.

    [[illustration era=ERA_MEDIEVAL: a cathedral rising over a walled town]]
  TEXT

  setup do
    game = Game.create!(name: "Illustrated Game", game_speed: "GAMESPEED_QUICK")
    @chronicle = game.chronicles.create!(model: "test-model", content: CONTENT)
    @dir = Dir.mktmpdir
  end

  teardown { FileUtils.remove_entry(@dir) }

  test "asks for one image per marker, with the marker's prompt" do
    client = FakeImageClient.new
    illustrate(client)

    assert_equal ChronicleIllustrations.new(CONTENT).markers.map(&:prompt), client.prompts
  end

  test "writes each image under the chronicle, named by the marker's index" do
    illustrate(FakeImageClient.new)

    assert_equal %w[1.jpg 2.jpg], Dir.children(File.join(@dir, @chronicle.id.to_s)).sort
  end

  test "writes the bytes the client returned" do
    illustrate(FakeImageClient.new)

    assert_includes File.binread(File.join(@dir, @chronicle.id.to_s, "2.jpg")), "a cathedral rising over a walled town"
  end

  test "reports the paths it wrote" do
    result = illustrate(FakeImageClient.new)

    assert_equal [ 1, 2 ].map { |i| File.join(@dir, @chronicle.id.to_s, "#{i}.jpg") }, result.paths.map(&:to_s)
  end

  test "keeps going after an image fails" do
    illustrate(FakeImageClient.new(failing: [ "triremes" ]))

    assert_equal %w[2.jpg], Dir.children(File.join(@dir, @chronicle.id.to_s))
  end

  test "reports which markers failed and why" do
    result = illustrate(FakeImageClient.new(failing: [ "triremes" ]))

    assert_equal({ 1 => "Workers AI answered 500" }, result.failures)
  end

  test "asks for nothing when the chronicle has no markers" do
    @chronicle.update!(content: "For a generation the borders did not move.")
    client = FakeImageClient.new
    illustrate(client)

    assert_empty client.prompts
  end

  private

  def illustrate(client) = IllustrateChronicle.new(@chronicle, image_client: client, dir: @dir).call
end
