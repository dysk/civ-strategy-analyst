require "test_helper"
require "stringio"

class CivCliTest < ActiveSupport::TestCase
  SAMPLE_PATH = Rails.root.join("test/fixtures/files/sample_game.jsonl")

  setup do
    @out = StringIO.new
    @err = StringIO.new
  end

  test "import creates a game and prints a summary" do
    status = cli.run([ "import", SAMPLE_PATH.to_s, "--name", "CLI Test Game" ])

    assert_equal 0, status
    game = Game.find_by(name: "CLI Test Game")
    assert game.present?
    assert_match(/Imported game ##{game.id} "CLI Test Game": 6 events \(0 deduped\)/, @out.string)
    assert_match(/Rome, Greece/, @out.string)
  end

  # A logger that threw during the game is worth seeing at the prompt; a
  # clean import should not have to mention it.
  test "import reports logger failures when the log contains any" do
    cli.run([ "import", Rails.root.join("test/fixtures/files/logger_failure.jsonl").to_s, "--name", "Broken Logger" ])

    assert_match(/1 logger error/, @out.string)
  end

  test "import stays quiet about logger failures when there were none" do
    cli.run([ "import", SAMPLE_PATH.to_s, "--name", "CLI Test Game" ])

    refute_match(/logger error/, @out.string)
  end

  test "import accepts --lekmod-version and stores it on the game" do
    status = cli.run(
      [ "import", SAMPLE_PATH.to_s, "--name", "Modded Game", "--lekmod-version", "34.15" ]
    )

    assert_equal 0, status
    game = Game.find_by(name: "Modded Game")
    assert_equal "34.15", game.lekmod_version
  end

  test "import without a path prints usage to stderr and fails" do
    status = cli.run([ "import" ])

    assert_equal 1, status
    assert_match(/Usage: civ import/, @err.string)
  end

  test "analyze runs AnalyzeGame with the given options and prints where it saved" do
    game = Game.create!(name: "Analyze CLI Game")
    game.game_events.create!(
      seq: 1, session_index: 0, turn: 1, event_type: "snapshot", civ: "Rome",
      payload: { "event" => "snapshot", "turn" => 1, "civ" => "Rome", "score" => 10 }
    )
    stub = StubLlmClient.new(
      content: "## Final Standings\n\nRome wins.", input_tokens: 1000, output_tokens: 250, cost_usd: 0.0321
    )

    Dir.mktmpdir do |reports_dir|
      status = cli(llm_client: stub).run(
        [ "analyze", game.id.to_s, "--winner", "Rome", "--victory-type", "domination", "--reports-dir", reports_dir ]
      )

      assert_equal 0, status
    end

    assert_equal "Rome", stub.received[:model_input_winner]
    analysis = game.analyses.last
    assert_equal "Rome", analysis.digest["outcome"]["winner_civ"]
    assert_match(/Analysis ##{analysis.id} saved for game ##{game.id}/, @out.string)
    assert_match(/1000 in \+ 250 out tokens/, @out.string)
    assert_match(/\$0\.0321/, @out.string)
  end

  test "analyze accepts --lekmod-version as an override and persists it on the analysis" do
    game = Game.create!(name: "Modded Analyze Game", lekmod_version: "34.10")
    stub = StubLlmClient.new(content: "report")

    Dir.mktmpdir do |reports_dir|
      status = cli(llm_client: stub).run(
        [ "analyze", game.id.to_s, "--lekmod-version", "34.15", "--reports-dir", reports_dir ]
      )

      assert_equal 0, status
    end

    assert_equal "34.15", game.analyses.last.lekmod_version
  end

  test "analyze prints without cost details when the llm client doesn't report them" do
    game = Game.create!(name: "No Usage Game")
    stub = StubLlmClient.new(content: "report")

    Dir.mktmpdir do |reports_dir|
      status = cli(llm_client: stub).run([ "analyze", game.id.to_s, "--reports-dir", reports_dir ])
      assert_equal 0, status
    end

    assert_match(/Analysis #\d+ saved for game ##{game.id}/, @out.string)
    assert_no_match(/tokens/, @out.string)
  end

  test "analyze reports an unfinished answer and saves nothing" do
    game = Game.create!(name: "Cut Short Game")

    Dir.mktmpdir do |reports_dir|
      status = cli(llm_client: FailingLlmClient.new).run([ "analyze", game.id.to_s, "--reports-dir", reports_dir ])

      assert_equal 1, status
      assert_empty Dir.children(reports_dir)
    end

    assert_match(/max_tokens/, @err.string)
    assert_empty game.analyses
  end

  test "analyze without a game id prints usage to stderr and fails" do
    status = cli.run([ "analyze" ])

    assert_equal 1, status
    assert_match(/Usage: civ analyze/, @err.string)
  end

  test "analyze with an unknown game id reports not found" do
    status = cli.run([ "analyze", "999999" ])

    assert_equal 1, status
    assert_match(/Game #999999 not found/, @err.string)
  end

  test "chronicle writes a chronicle file for the game and prints where it landed and what it cost" do
    game = Game.create!(name: "Chronicle CLI Game", game_speed: "GAMESPEED_QUICK")
    game.game_events.create!(
      seq: 1, session_index: 0, turn: 1, event_type: "city_founded", civ: "Rome",
      payload: { "event" => "city_founded", "turn" => 1, "civ" => "Rome", "city" => "Rome" }
    )
    stub = StubLlmClient.new(
      content: "In the first years of the world...", input_tokens: 900, output_tokens: 300, cost_usd: 0.0421
    )

    Dir.mktmpdir do |reports_dir|
      status = cli(llm_client: stub).run(
        [ "chronicle", game.id.to_s, "--model", "test-model", "--reports-dir", reports_dir ]
      )

      assert_equal 0, status
      assert_match(/Chronicle saved to #{Regexp.escape(reports_dir)}/, @out.string)
    end

    assert_match(/model: test-model/, @out.string)
    assert_match(/900 in \+ 300 out tokens/, @out.string)
    assert_match(/\$0\.0421/, @out.string)
  end

  test "chronicle prints without cost details when the llm client doesn't report them" do
    game = Game.create!(name: "No Usage Chronicle Game", game_speed: "GAMESPEED_QUICK")
    stub = StubLlmClient.new(content: "chronicle")

    Dir.mktmpdir do |reports_dir|
      assert_equal 0, cli(llm_client: stub).run([ "chronicle", game.id.to_s, "--reports-dir", reports_dir ])
    end

    assert_no_match(/tokens/, @out.string)
  end

  test "chronicle reports an unfinished answer and saves nothing" do
    game = Game.create!(name: "Cut Short Chronicle Game", game_speed: "GAMESPEED_QUICK")

    Dir.mktmpdir do |reports_dir|
      status = cli(llm_client: FailingLlmClient.new).run([ "chronicle", game.id.to_s, "--reports-dir", reports_dir ])

      assert_equal 1, status
      assert_empty Dir.children(reports_dir)
    end

    assert_match(/max_tokens/, @err.string)
    assert_empty game.chronicles
  end

  test "chronicle without a game id prints usage to stderr and fails" do
    status = cli.run([ "chronicle" ])

    assert_equal 1, status
    assert_match(/Usage: civ chronicle/, @err.string)
  end

  test "chronicle with an unknown game id reports not found" do
    status = cli.run([ "chronicle", "999999" ])

    assert_equal 1, status
    assert_match(/Game #999999 not found/, @err.string)
  end

  test "illustrate draws the chronicle's images and prints how many and where" do
    chronicle = chronicle_with(ILLUSTRATED_CONTENT)

    Dir.mktmpdir do |dir|
      status = cli(image_client: StubImageClient.new).run([ "illustrate", chronicle.id.to_s, "--dir", dir ])

      assert_equal 0, status
      assert_match(/2 illustrations saved to #{Regexp.escape(File.join(dir, chronicle.id.to_s))}/, @out.string)
    end
  end

  test "illustrate reports each failed image on stderr and fails" do
    chronicle = chronicle_with(ILLUSTRATED_CONTENT)

    Dir.mktmpdir do |dir|
      status = cli(image_client: StubImageClient.new(failing: "triremes"))
        .run([ "illustrate", chronicle.id.to_s, "--dir", dir ])

      assert_equal 1, status
    end

    assert_match(/Illustration 1 failed: Workers AI answered 500/, @err.string)
  end

  test "illustrate says so when the chronicle marks no illustrations" do
    chronicle = chronicle_with("For a generation the borders did not move.")

    Dir.mktmpdir do |dir|
      assert_equal 0, cli(image_client: StubImageClient.new).run([ "illustrate", chronicle.id.to_s, "--dir", dir ])
    end

    assert_match(/Chronicle ##{chronicle.id} marks no illustrations/, @out.string)
  end

  test "illustrate refuses an image model it has no settings for" do
    chronicle = chronicle_with(ILLUSTRATED_CONTENT)

    status = cli.run([ "illustrate", chronicle.id.to_s, "--model", "@cf/unknown/model" ])

    assert_equal [ 1, true ], [ status, @err.string.include?("Unknown image model \"@cf/unknown/model\"") ]
  end

  test "illustrate without a chronicle id prints usage to stderr and fails" do
    status = cli.run([ "illustrate" ])

    assert_equal 1, status
    assert_match(/Usage: civ illustrate/, @err.string)
  end

  test "illustrate with an unknown chronicle id reports not found" do
    status = cli.run([ "illustrate", "999999" ])

    assert_equal 1, status
    assert_match(/Chronicle #999999 not found/, @err.string)
  end

  test "list prints a message when there are no games" do
    Game.destroy_all

    status = cli.run([ "list" ])

    assert_equal 0, status
    assert_match(/No games imported yet/, @out.string)
  end

  test "list prints each game with its analysis status" do
    analyzed = Game.create!(name: "Analyzed Game", completed: true)
    analyzed.analyses.create!(model: "m", report: "r", digest: {})
    not_analyzed = Game.create!(name: "Fresh Game")

    status = cli.run([ "list" ])

    assert_equal 0, status
    assert_match(/##{analyzed.id}\s+Analyzed Game\s+\(analyzed, completed\)/, @out.string)
    assert_match(/##{not_analyzed.id}\s+Fresh Game\s+\(not analyzed\)/, @out.string)
  end

  private

  ILLUSTRATED_CONTENT = <<~TEXT
    [[illustration era=ERA_CLASSICAL: a fleet of triremes leaving harbour]]

    [[illustration era=ERA_MEDIEVAL: a cathedral rising over a walled town]]
  TEXT

  def chronicle_with(content)
    Game.create!(name: "Illustrated CLI Game").chronicles.create!(model: "test-model", content: content)
  end

  def cli(llm_client: nil, image_client: nil)
    CivCli.new(out: @out, err: @err, llm_client: llm_client, image_client: image_client)
  end

  # Fails the prompts that mention the given scene.
  class StubImageClient
    def initialize(failing: nil)
      @failing = failing
    end

    def call(prompt:)
      raise ImageClient::Error, "Workers AI answered 500" if @failing && prompt.include?(@failing)

      "image"
    end
  end

  class FailingLlmClient
    def call(**)
      raise LlmClient::Error, "The answer stopped at max_tokens"
    end
  end

  class StubLlmClient
    attr_reader :received

    def initialize(content:, input_tokens: nil, output_tokens: nil, cost_usd: nil)
      @response = LlmClient::Response.new(
        content: content, input_tokens: input_tokens, output_tokens: output_tokens, cost_usd: cost_usd
      )
    end

    def call(model:, system_prompt:, input:)
      @received = { model_input_winner: JSON.parse(input).dig("outcome", "winner_civ") }
      @response
    end
  end
end
