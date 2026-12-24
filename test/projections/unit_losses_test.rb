require "test_helper"

class UnitLossesTest < ActiveSupport::TestCase
  setup do
    @game = Game.create!(name: "Unit Losses Test Game")
    @seq = 0
  end

  test "applicable when the log carries a reconciled cause" do
    lost("Babylon", "UNIT_WARRIOR", 10, cause: "killed", killer: "Barbarians", confidence: "inferred")

    assert_predicate losses, :applicable?
  end

  test "not applicable on a log the reconciler never touched" do
    lost("Babylon", "UNIT_WARRIOR", 10, killed_by: "Philippines")

    assert_not_predicate losses, :applicable?
  end

  test "reads the cause, the confidence and the killer off a death" do
    event = lost("Babylon", "UNIT_RIFLEMAN", 10, cause: "killed", killer: "Philippines", confidence: "confirmed")

    assert_equal :killed, losses.cause(event)
    assert_equal :confirmed, losses.confidence(event)
    assert_equal "Philippines", losses.killer(event)
  end

  test "names the captor of a civilian lost with the city it stood in" do
    event = lost("Arabia", "UNIT_CARAVAN", 144, cause: "city_captured",
                 captured_by: "Babylon", confidence: "confirmed")

    assert_equal :city_captured, losses.cause(event)
    assert_equal "Babylon", losses.killer(event)
  end

  test "a removal the reconciler called used up names nobody" do
    event = lost("Arabia", "UNIT_CARAVAN", 60, cause: "used_up", confidence: "confirmed")

    assert_equal :used_up, losses.cause(event)
    assert_nil losses.killer(event)
  end

  # The reconciler's great-person list omits the mod's unique great people,
  # so a Dalai Lama expended arrives as a barbarian kill by elimination.
  test "a great person outside the reconciler's own list is unclassified" do
    event = lost("Tibet", "UNIT_DALAILAMA", 80, cause: "killed", killer: "Barbarians", confidence: "inferred")

    assert_nil losses.cause(event)
    assert_nil losses.confidence(event)
    assert_nil losses.killer(event)
  end

  # The reconciler matches unit_killed before it falls through to its
  # by-elimination branch, so a confirmed kill is evidence for any unit.
  test "a great person outside the reconciler's own list keeps a kill the record confirmed" do
    event = lost("Tibet", "UNIT_DALAILAMA", 80, cause: "killed", killer: "Greece", confidence: "confirmed")

    assert_equal "Greece", losses.killer(event)
  end

  test "a khan's inferred kill is unclassified, because the reconciler doesn't know the khan" do
    event = lost("Mongolia", "UNIT_MONGOLIAN_KHAN", 80, cause: "killed", killer: "Barbarians", confidence: "inferred")

    assert_nil losses.cause(event)
  end

  test "a great person the reconciler does know keeps its cause" do
    event = lost("Babylon", "UNIT_PROPHET", 80, cause: "expended", confidence: "confirmed")

    assert_equal :expended, losses.cause(event)
  end

  test "an ordinary unit on an unreconciled log is unclassified" do
    event = lost("Babylon", "UNIT_WARRIOR", 10, killed_by: "Philippines")

    assert_nil losses.cause(event)
    assert_nil losses.killer(event)
  end

  # The game removes the old unit and creates its replacement, so an upgrade
  # logs a unit_lost. The reconciler has no rule for it and blames barbarians.
  test "a unit upgraded that turn was not killed" do
    event = lost("Babylon", "UNIT_WARRIOR", 60, cause: "killed", killer: "Barbarians", confidence: "inferred")
    upgraded("Babylon", "UNIT_WARRIOR", 60)

    assert_equal :upgraded, losses.cause(event)
    assert_equal :confirmed, losses.confidence(event)
    assert_nil losses.killer(event)
  end

  test "one upgrade explains one loss, not every loss of that type" do
    events = Array.new(2) do
      lost("Babylon", "UNIT_WARRIOR", 60, cause: "killed", killer: "Barbarians", confidence: "inferred")
    end
    upgraded("Babylon", "UNIT_WARRIOR", 60)

    assert_equal %i[killed upgraded], events.map { |event| losses.cause(event) }.sort
  end

  test "an upgrade leaves a kill the record confirmed alone and claims the other loss" do
    fallen = lost("Babylon", "UNIT_WARRIOR", 60, cause: "killed", killer: "Philippines", confidence: "confirmed")
    replaced = lost("Babylon", "UNIT_WARRIOR", 60, cause: "killed", killer: "Barbarians", confidence: "inferred")
    upgraded("Babylon", "UNIT_WARRIOR", 60)

    assert_equal %i[killed upgraded], [ fallen, replaced ].map { |event| losses.cause(event) }
  end

  test "an upgrade explains no loss of another civilization, turn or unit type" do
    event = lost("Babylon", "UNIT_WARRIOR", 60, cause: "killed", killer: "Barbarians", confidence: "inferred")
    upgraded("Philippines", "UNIT_WARRIOR", 60)
    upgraded("Babylon", "UNIT_WARRIOR", 61)
    upgraded("Babylon", "UNIT_ARCHER", 60)

    assert_equal :killed, losses.cause(event)
  end

  # The game logs upgrades itself, so they are known without the reconciler.
  test "an upgrade is recognised on an unreconciled log, which stays unable to answer for the rest" do
    event = lost("Babylon", "UNIT_WARRIOR", 60)
    upgraded("Babylon", "UNIT_WARRIOR", 60)

    assert_equal :upgraded, losses.cause(event)
    assert_not_predicate losses, :applicable?
  end

  private

  def losses = @losses ||= UnitLosses.new(@game)

  def upgraded(civ, from, turn)
    @game.game_events.create!(
      seq: @seq += 1, session_index: 0, turn: turn, event_type: "unit_upgraded", civ: civ,
      payload: { "event" => "unit_upgraded", "turn" => turn, "civ" => civ, "from" => from, "to" => "UNIT_SWORDSMAN" }
    )
  end

  def lost(civ, unit, turn, extra = {})
    @game.game_events.create!(
      seq: @seq += 1, session_index: 0, turn: turn, event_type: "unit_lost", civ: civ,
      payload: extra.stringify_keys.merge("event" => "unit_lost", "turn" => turn, "civ" => civ, "unit" => unit)
    )
  end
end
