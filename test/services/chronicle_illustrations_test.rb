require "test_helper"

class ChronicleIllustrationsTest < ActiveSupport::TestCase
  test "reads the era and scene of a marker" do
    marker = markers_in(<<~TEXT).first
      The walls of Babylon burned for three days.

      [[illustration era=ERA_MEDIEVAL: archers on burning city walls at dusk]]
    TEXT

    assert_equal [ "ERA_MEDIEVAL", "archers on burning city walls at dusk" ], [ marker.era, marker.scene ]
  end

  test "numbers markers from one in the order they appear" do
    markers = markers_in(<<~TEXT)
      [[illustration era=ERA_CLASSICAL: a fleet of triremes leaving harbour]]

      Years passed.

      [[illustration era=ERA_MEDIEVAL: a cathedral rising over a walled town]]
    TEXT

    assert_equal [ 1, 2 ], markers.map(&:index)
  end

  test "reads a marker without an era" do
    marker = markers_in("[[illustration: settlers raising tents by a river]]").first

    assert_nil marker.era
  end

  test "reads a marker with an empty era as one without an era" do
    marker = markers_in("[[illustration era=: settlers raising tents by a river]]").first

    assert_nil marker.era
  end

  test "ignores a marker inside a line of prose" do
    markers = markers_in("The king said [[illustration era=ERA_MEDIEVAL: a feast]] and left.")

    assert_empty markers
  end

  test "ignores a marker without a scene" do
    assert_empty markers_in("[[illustration era=ERA_MEDIEVAL]]")
  end

  test "finds no markers in a chronicle without them" do
    assert_empty markers_in("For a generation the borders did not move.")
  end

  test "builds the prompt from the scene and the style of its era" do
    marker = markers_in("[[illustration era=ERA_MEDIEVAL: a cathedral rising over a walled town]]").first

    assert_match(/\Aa cathedral rising over a walled town, .*illuminated manuscript/, marker.prompt)
  end

  test "draws the classical era in the ancient style" do
    marker = markers_in("[[illustration era=ERA_CLASSICAL: a fleet of triremes]]").first

    assert_includes marker.prompt, "fresco"
  end

  # The log never records ERA_ANCIENT, since every civ starts there, so a
  # moment before the first era lead reaches the chronicle without an era.
  test "draws a marker without an era in the ancient style" do
    marker = markers_in("[[illustration: settlers raising tents by a river]]").first

    assert_includes marker.prompt, "fresco"
  end

  test "draws an era it does not know as an oil painting" do
    marker = markers_in("[[illustration era=ERA_STEAMPUNK: airships over a harbour]]").first

    assert_includes marker.prompt, "oil painting"
  end

  # The chronicle LLM writes markers the way the prompt shows them, so the
  # prompt's examples must be markers this class reads.
  test "the chronicle prompt shows a marker the parser reads" do
    refute_empty markers_in(chronicle_prompt)
  end

  test "the markers the chronicle prompt shows name an era the styles know, or none" do
    eras = markers_in(chronicle_prompt).filter_map(&:era)

    assert eras.all? { |era| ChronicleIllustrations::STYLES.key?(era) }, "unknown eras in the prompt: #{eras.inspect}"
  end

  private

  def markers_in(content) = ChronicleIllustrations.new(content).markers

  def chronicle_prompt = File.read(ChronicleGame::PROMPT_PATH)
end
