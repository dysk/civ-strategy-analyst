require "test_helper"

class ChroniclesControllerTest < ActionDispatch::IntegrationTest
  test "index lists chronicles newest first with their language" do
    game = Game.create!(name: "History Game")
    travel_to(2.days.ago) { game.chronicles.create!(model: "m", content: "older", digest: {}, lang: "en") }
    travel_to(1.day.ago) { game.chronicles.create!(model: "m", content: "newer", digest: {}, lang: "pl") }

    get game_chronicles_url(game)

    assert_response :success
    assert_equal %w[pl en], css_select("td.lang").map { |cell| cell.text.strip }
  end

  test "index links each chronicle to its own page" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(model: "m", content: "chronicle", digest: {})

    get game_chronicles_url(game)

    assert_select "a[href=?]", game_chronicle_path(game, chronicle)
  end

  test "show links to the list of all the game's chronicles" do
    game = Game.create!(name: "History Game")
    game.chronicles.create!(model: "m", content: "older", digest: {})
    chronicle = game.chronicles.create!(model: "m", content: "newer", digest: {})

    get game_chronicle_url(game, chronicle)

    assert_select "a[href=?]", game_chronicles_path(game), text: "View all 2 chronicles"
  end

  test "show renders a specific chronicle's content as markdown" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(model: "m", content: "# A Chronicle", digest: {})

    get game_chronicle_url(game, chronicle)

    assert_response :success
    assert_select "h1", "A Chronicle"
    assert_match "m", response.body
  end

  test "show 404s for a chronicle id that doesn't belong to the game" do
    game = Game.create!(name: "History Game")
    other_game = Game.create!(name: "Other Game")
    other_chronicle = other_game.chronicles.create!(model: "m", content: "chronicle", digest: {})

    get game_chronicle_url(game, other_chronicle)

    assert_response :not_found
  end

  test "show links to the prompt snapshot" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(model: "m", content: "chronicle", digest: {}, prompt: "system prompt text")

    get game_chronicle_url(game, chronicle)

    assert_response :success
    assert_select "a[href=?]", prompt_game_chronicle_path(game, chronicle)
  end

  test "prompt displays the snapshot of the prompt used to generate the chronicle" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(model: "m", content: "chronicle", digest: {}, prompt: "You are a chronicler.")

    get prompt_game_chronicle_url(game, chronicle)

    assert_response :success
    assert_match "You are a chronicler.", response.body
  end

  test "prompt 404s for a chronicle id that doesn't belong to the game" do
    game = Game.create!(name: "History Game")
    other_game = Game.create!(name: "Other Game")
    other_chronicle = other_game.chronicles.create!(model: "m", content: "chronicle", digest: {})

    get prompt_game_chronicle_url(game, other_chronicle)

    assert_response :not_found
  end

  test "show links to the digest snapshot" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(model: "m", content: "chronicle", digest: {})

    get game_chronicle_url(game, chronicle)

    assert_response :success
    assert_select "a[href=?]", digest_game_chronicle_path(game, chronicle)
  end

  test "digest renders every top-level projection as its own collapsible section" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(
      model: "m", content: "chronicle",
      digest: { "roster" => [ { "civ" => "ROME" } ], "espionage" => { "applicable" => false } }
    )

    get digest_game_chronicle_url(game, chronicle)

    assert_response :success
    assert_select "details summary", text: /roster/
    assert_select "details summary", text: /espionage/
    assert_match "ROME", response.body
  end

  test "digest 404s for a chronicle id that doesn't belong to the game" do
    game = Game.create!(name: "History Game")
    other_game = Game.create!(name: "Other Game")
    other_chronicle = other_game.chronicles.create!(model: "m", content: "chronicle", digest: {})

    get digest_game_chronicle_url(game, other_chronicle)

    assert_response :not_found
  end

  test "show does not render the prompt or the raw digest inline" do
    game = Game.create!(name: "History Game")
    chronicle = game.chronicles.create!(
      model: "m", content: "chronicle", digest: { "roster" => [ { "civ" => "ROME" } ] },
      prompt: "a very distinctive system prompt sentence"
    )

    get game_chronicle_url(game, chronicle)

    assert_response :success
    assert_no_match "a very distinctive system prompt sentence", response.body
    assert_no_match "ROME", response.body
  end

  test "show puts a drawn illustration where its marker was" do
    chronicle = illustrated_chronicle
    draw(chronicle)

    get game_chronicle_url(chronicle.game, chronicle)

    assert_select "img[src=?][alt=?]", illustration_game_chronicle_path(chronicle.game, chronicle, index: 1),
                  "a fleet of triremes leaving harbour"
  end

  test "show hides the marker text of a drawn illustration" do
    chronicle = illustrated_chronicle
    draw(chronicle)

    get game_chronicle_url(chronicle.game, chronicle)

    assert_no_match "[[illustration", response.body
  end

  test "show drops a marker whose illustration has not been drawn" do
    chronicle = illustrated_chronicle

    get game_chronicle_url(chronicle.game, chronicle)

    assert_select "img", count: 0
  end

  test "show hides the marker text of an illustration not drawn yet" do
    chronicle = illustrated_chronicle

    get game_chronicle_url(chronicle.game, chronicle)

    assert_no_match "[[illustration", response.body
  end

  test "illustration serves the drawn image as a jpeg" do
    chronicle = illustrated_chronicle
    draw(chronicle)

    get illustration_game_chronicle_url(chronicle.game, chronicle, index: 1)

    assert_equal [ "image/jpeg", "JPEG BYTES" ], [ response.media_type, response.body ]
  end

  test "illustration 404s for an image that has not been drawn" do
    chronicle = illustrated_chronicle

    get illustration_game_chronicle_url(chronicle.game, chronicle, index: 1)

    assert_response :not_found
  end

  test "illustration 404s for an index that is not a number" do
    chronicle = illustrated_chronicle
    draw(chronicle)

    get "/games/#{chronicle.game.id}/chronicles/#{chronicle.id}/illustrations/..%2F..%2Fsecret"

    assert_response :not_found
  end

  private

  # Answers every prompt with the same bytes.
  class StubImageClient
    def call(prompt:) = "JPEG BYTES"
  end

  def illustrated_chronicle
    content = "The fleets left harbour.\n\n[[illustration era=ERA_CLASSICAL: a fleet of triremes leaving harbour]]\n"
    Game.create!(name: "Illustrated Game").chronicles.create!(model: "m", content: content, digest: {})
  end

  def draw(chronicle)
    illustrator = IllustrateChronicle.new(chronicle, image_client: StubImageClient.new)
    (@drawn_dirs ||= []) << illustrator.dir
    illustrator.call
  end

  teardown { @drawn_dirs&.each { |dir| FileUtils.rm_rf(dir) } }
end
