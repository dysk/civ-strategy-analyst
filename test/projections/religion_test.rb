require "test_helper"

class ReligionTest < ActiveSupport::TestCase
  setup do
    @game = Game.create!(name: "Religion Test Game")
    @seq = 0
  end

  test "applicable? is false when the log carries no city_converted" do
    assert_not Religion.new(@game).applicable?
  end

  test "applicable? is true once a conversion is logged" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")

    assert Religion.new(@game).applicable?
  end

  test "a single conversion is a hold running from that turn to itself" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")

    hold = Religion.new(@game).holds("India").first
    assert_equal({ civ: "India", city: "Delhi", religion: "RELIGION_HINDUISM",
                   from_turn: 50, to_turn: 50, settled: false },
                 hold)
  end

  test "repeated rows for the same religion are one hold, not one per row" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(55, "India", "Delhi", "RELIGION_HINDUISM")
    converted(60, "India", "Delhi", "RELIGION_HINDUISM")

    holds = Religion.new(@game).holds("India")
    assert_equal 1, holds.size
    assert_equal [ 50, 60 ], holds.first.values_at(:from_turn, :to_turn)
  end

  test "a different religion starts a new hold and closes the one before it" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(55, "India", "Delhi", "RELIGION_HINDUISM")
    converted(60, "India", "Delhi", "RELIGION_CATHOLICISM")

    holds = Religion.new(@game).holds("India")
    assert_equal %w[RELIGION_HINDUISM RELIGION_CATHOLICISM], holds.map { |h| h[:religion] }
    assert_equal [ 50, 55 ], holds.first.values_at(:from_turn, :to_turn)
    assert_equal [ 60, 60 ], holds.last.values_at(:from_turn, :to_turn)
  end

  # Vijayanagara, turns 105-110 (docs/religion.md): a three-way contested city
  # can flip its majority twice in a single turn.
  test "two different religions logged on the same turn are two zero-span holds" do
    converted(105, "India", "Vijayanagara", "RELIGION_CATHOLICISM")
    converted(105, "India", "Vijayanagara", "RELIGION_PROTESTANTISM")

    holds = Religion.new(@game).holds("India")
    assert_equal [ [ "RELIGION_CATHOLICISM", 105, 105 ], [ "RELIGION_PROTESTANTISM", 105, 105 ] ],
                 holds.map { |h| h.values_at(:religion, :from_turn, :to_turn) }
  end

  test "a hold with no later transition runs open-ended to the last row seen" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(80, "India", "Delhi", "RELIGION_HINDUISM")

    hold = Religion.new(@game).holds("India").first
    assert_equal 80, hold[:to_turn]
  end

  # Vijayanagara again (docs/religion.md): city_converted has nothing between
  # turn 137 and turn 168 because losing a religion to atheism is never
  # logged, but a silent atheism round-trip through that gap still shows up
  # in city_snapshot as the religion field going absent - so two rows naming
  # the same religion either side of that absence are two holds, not one.
  test "a snapshot's absent religion field mid-run splits it into two holds" do
    converted(110, "India", "Vijayanagara", "RELIGION_HINDUISM")
    snapshot(150, "India", "Vijayanagara")
    converted(168, "India", "Vijayanagara", "RELIGION_HINDUISM")

    holds = Religion.new(@game).holds("India")
    assert_equal [ [ "RELIGION_HINDUISM", 110, 110 ], [ "RELIGION_HINDUISM", 168, 168 ] ],
                 holds.map { |h| h.values_at(:religion, :from_turn, :to_turn) }
  end

  test "a snapshot confirming the same religion mid-run does not split it" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    snapshot(52, "India", "Delhi", religion: "RELIGION_HINDUISM")
    converted(55, "India", "Delhi", "RELIGION_HINDUISM")

    holds = Religion.new(@game).holds("India")
    assert_equal 1, holds.size
    assert_equal [ 50, 55 ], holds.first.values_at(:from_turn, :to_turn)
  end

  test "two separate silent gaps split a run into three holds" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    snapshot(55, "India", "Delhi")
    converted(60, "India", "Delhi", "RELIGION_HINDUISM")
    snapshot(65, "India", "Delhi")
    converted(70, "India", "Delhi", "RELIGION_HINDUISM")

    holds = Religion.new(@game).holds("India")
    assert_equal [ [ 50, 50 ], [ 60, 60 ], [ 70, 70 ] ], holds.map { |h| h.values_at(:from_turn, :to_turn) }
  end

  test "an absent-religion snapshot outside the gap between two rows does not split them" do
    snapshot(40, "India", "Delhi")
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(60, "India", "Delhi", "RELIGION_HINDUISM")
    snapshot(70, "India", "Delhi")

    holds = Religion.new(@game).holds("India")
    assert_equal 1, holds.size
    assert_equal [ 50, 60 ], holds.first.values_at(:from_turn, :to_turn)
  end

  test "a split hold's settled check runs against its own new boundary, not the original run's" do
    converted(110, "India", "Vijayanagara", "RELIGION_HINDUISM")
    snapshot(150, "India", "Vijayanagara")
    converted(168, "India", "Vijayanagara", "RELIGION_HINDUISM")

    first_hold = Religion.new(@game).holds("India").first
    assert_not first_hold[:settled]
  end

  test "each city's holds are reconstructed independently" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(52, "India", "Vijayanagara", "RELIGION_CATHOLICISM")
    converted(60, "India", "Delhi", "RELIGION_CATHOLICISM")

    holds = Religion.new(@game).holds("India")
    assert_equal %w[Delhi Vijayanagara Delhi], holds.map { |h| h[:city] }
  end

  test "holds are ordered by from_turn across cities" do
    converted(60, "India", "Delhi", "RELIGION_HINDUISM")
    converted(50, "India", "Vijayanagara", "RELIGION_CATHOLICISM")

    holds = Religion.new(@game).holds("India")
    assert_equal [ 50, 60 ], holds.map { |h| h[:from_turn] }
  end

  test "holds(civ) filters to that civ; holds() with no argument returns every civ's" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(52, "Tibet", "Lhasa", "RELIGION_BUDDHISM")

    religion = Religion.new(@game)
    assert_equal %w[India], religion.holds("India").map { |h| h[:civ] }
    assert_equal %w[India Tibet], religion.holds.map { |h| h[:civ] }.sort
  end

  # No city_snapshot anywhere in this game, so settled falls back to a plain
  # span - the user's own calibration, same footing as WONDER_RACE_MIN_INVESTED.
  test "settled falls back to a span once it crosses the threshold, with no snapshot to check against" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(54, "India", "Delhi", "RELIGION_HINDUISM")

    assert Religion.new(@game).holds("India").first[:settled]
  end

  test "a flicker shorter than the threshold is not settled with nothing to confirm it" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(52, "India", "Delhi", "RELIGION_HINDUISM")

    assert_not Religion.new(@game).holds("India").first[:settled]
  end

  # The event stream alone cannot tell a same-turn flicker from a lasting
  # conversion; a snapshot naming the same religion afterward can.
  test "a later city_snapshot naming the same religion settles a hold too short to prove itself" do
    converted(105, "India", "Vijayanagara", "RELIGION_HINDUISM")
    snapshot(107, "India", "Vijayanagara", religion: "RELIGION_HINDUISM")

    assert Religion.new(@game).holds("India").first[:settled]
  end

  test "a later city_snapshot naming a different religion means the hold never settled" do
    converted(105, "India", "Vijayanagara", "RELIGION_HINDUISM")
    snapshot(107, "India", "Vijayanagara", religion: "RELIGION_PROTESTANTISM")

    assert_not Religion.new(@game).holds("India").first[:settled]
  end

  # The omit rule: no majority religion is an absent field, not a null one.
  test "a later city_snapshot with no religion field at all means the hold never settled" do
    converted(105, "India", "Vijayanagara", "RELIGION_HINDUISM")
    snapshot(107, "India", "Vijayanagara")

    assert_not Religion.new(@game).holds("India").first[:settled]
  end

  # The snapshot channel outranks the span even when the span alone would
  # have been enough - it is the more trustworthy of the two per docs/religion.md.
  test "a contradicting snapshot overrules a span that would otherwise settle the hold" do
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(56, "India", "Delhi", "RELIGION_HINDUISM")
    snapshot(58, "India", "Delhi", religion: "RELIGION_CATHOLICISM")

    assert_not Religion.new(@game).holds("India").first[:settled]
  end

  test "a snapshot only before the hold started does not count as confirmation" do
    snapshot(40, "India", "Delhi", religion: "RELIGION_PANTHEON")
    converted(50, "India", "Delhi", "RELIGION_HINDUISM")
    converted(52, "India", "Delhi", "RELIGION_HINDUISM")

    assert_not Religion.new(@game).holds("India").first[:settled]
  end

  # Neither unit's spread action fires a hook at all (docs/religion.md); the
  # only trace is their own unit_lost, since both kill(true) themselves
  # right after acting. An absent killed_by is that self-kill; a present one
  # means an enemy did it, so nothing was actually spread.
  test "missionary_uses infers a use from a missionary's unlaid death" do
    unit_lost(80, "India", "UNIT_MISSIONARY", city: "Delhi", x: 12, y: 4)

    assert_equal [ { turn: 80, city: "Delhi", owner: nil, located: :logged, x: 12, y: 4, inferred: true } ],
                 Religion.new(@game).missionary_uses("India")
  end

  # A use is only worth reading next to a hold if it carries a place, and
  # the loss record almost never names one - 7 of 116 uses across the five
  # logs. The plot it does carry is what names the city.
  test "a use is placed by the land it happened on" do
    founded("India", "Delhi", 1, 10, 10)
    unit_lost(80, "India", "UNIT_MISSIONARY", x: 10, y: 11)

    assert_equal [ { turn: 80, city: "Delhi", owner: "India", located: :owned, x: 10, y: 11, inferred: true } ],
                 Religion.new(@game).missionary_uses("India")
  end

  test "a use on a rival's land names the rival's city, which is the common case" do
    founded("Tibet", "Lhasa", 1, 20, 20)
    unit_lost(80, "India", "UNIT_MISSIONARY", x: 20, y: 21)

    assert_equal({ turn: 80, city: "Lhasa", owner: "Tibet", located: :owned, x: 20, y: 21, inferred: true },
                 Religion.new(@game).missionary_uses("India").first)
  end

  test "a use outside everybody's borders is placed by the nearest city, as an inference" do
    founded("India", "Delhi", 1, 10, 10)
    unit_lost(80, "India", "UNIT_MISSIONARY", x: 13, y: 10)

    assert_equal :nearest, Religion.new(@game).missionary_uses("India").first[:located]
  end

  test "a use nothing can place leaves the place open" do
    unit_lost(80, "India", "UNIT_MISSIONARY", x: 13, y: 10)

    assert_equal({ turn: 80, city: nil, owner: nil, located: nil, x: 13, y: 10, inferred: true },
                 Religion.new(@game).missionary_uses("India").first)
  end

  test "missionary_uses excludes a missionary killed by an enemy" do
    unit_lost(80, "India", "UNIT_MISSIONARY", city: "Delhi", killed_by: "Rome")

    assert_equal [], Religion.new(@game).missionary_uses("India")
  end

  test "inquisitor_uses infers a use from an inquisitor's unlaid death, the same as a missionary" do
    unit_lost(90, "India", "UNIT_INQUISITOR", city: "Vijayanagara")

    assert_equal [ { turn: 90, city: "Vijayanagara", owner: nil, located: :logged, x: nil, y: nil, inferred: true } ],
                 Religion.new(@game).inquisitor_uses("India")
  end

  test "inquisitor_uses excludes an inquisitor killed by an enemy" do
    unit_lost(90, "India", "UNIT_INQUISITOR", killed_by: "Rome")

    assert_equal [], Religion.new(@game).inquisitor_uses("India")
  end

  test "missionary_uses and inquisitor_uses don't leak into each other" do
    unit_lost(80, "India", "UNIT_MISSIONARY")
    unit_lost(90, "India", "UNIT_INQUISITOR")

    assert_equal [ 80 ], Religion.new(@game).missionary_uses("India").map { |u| u[:turn] }
    assert_equal [ 90 ], Religion.new(@game).inquisitor_uses("India").map { |u| u[:turn] }
  end

  test "missionary_uses filters to the given civ" do
    unit_lost(80, "India", "UNIT_MISSIONARY")
    unit_lost(85, "Tibet", "UNIT_MISSIONARY")

    assert_equal [ 80 ], Religion.new(@game).missionary_uses("India").map { |u| u[:turn] }
  end

  test "missionary_uses is ordered earliest first" do
    unit_lost(90, "India", "UNIT_MISSIONARY")
    unit_lost(80, "India", "UNIT_MISSIONARY")

    assert_equal [ 80, 90 ], Religion.new(@game).missionary_uses("India").map { |u| u[:turn] }
  end

  test "faith_purchases groups what a civ bought with faith by item, with the turns" do
    completed(90, "India", "unit_trained", "unit" => "UNIT_MISSIONARY", "bought_with" => "faith")
    completed(80, "India", "unit_trained", "unit" => "UNIT_MISSIONARY", "bought_with" => "faith")
    completed(85, "India", "building_constructed", "building" => "BUILDING_PAGODA", "bought_with" => "faith")

    assert_equal [ { item: "UNIT_MISSIONARY", count: 2, turns: [ 80, 90 ] },
                   { item: "BUILDING_PAGODA", count: 1, turns: [ 85 ] } ],
                 Religion.new(@game).faith_purchases("India")
  end

  test "faith_purchases leaves out what gold or production paid for" do
    completed(80, "India", "unit_trained", "unit" => "UNIT_RIFLEMAN", "bought_with" => "gold")
    completed(85, "India", "building_constructed", "building" => "BUILDING_TEMPLE")

    assert_empty Religion.new(@game).faith_purchases("India")
  end

  test "faith_purchases filters to the given civ" do
    completed(80, "Siam", "unit_trained", "unit" => "UNIT_MISSIONARY", "bought_with" => "faith")

    assert_empty Religion.new(@game).faith_purchases("India")
  end

  private

  def completed(turn, civ, event_type, payload)
    @seq += 1
    @game.game_events.create!(seq: @seq, session_index: 0, turn: turn,
                              event_type: event_type, civ: civ, payload: payload)
  end

  def converted(turn, civ, city, religion)
    @seq += 1
    payload = { "event" => "city_converted", "turn" => turn, "civ" => civ, "city" => city, "religion" => religion }
    @game.game_events.create!(seq: @seq, session_index: 0, turn: turn,
                              event_type: "city_converted", civ: civ, payload: payload)
  end

  def snapshot(turn, civ, city, religion: nil)
    @seq += 1
    payload = { "event" => "city_snapshot", "turn" => turn, "civ" => civ, "city" => city }
    payload["religion"] = religion if religion
    @game.game_events.create!(seq: @seq, session_index: 0, turn: turn,
                              event_type: "city_snapshot", civ: civ, payload: payload)
  end

  def founded(civ, city, turn, x, y)
    @seq += 1
    @game.game_events.create!(
      seq: @seq, session_index: 0, turn: turn, event_type: "city_founded", civ: civ,
      payload: { "city" => city, "x" => x, "y" => y }
    )
  end

  def unit_lost(turn, civ, unit, city: nil, x: nil, y: nil, killed_by: nil)
    @seq += 1
    payload = { "event" => "unit_lost", "turn" => turn, "civ" => civ, "unit" => unit }
    payload["city"] = city if city
    payload["x"] = x if x
    payload["y"] = y if y
    payload["killed_by"] = killed_by if killed_by
    @game.game_events.create!(seq: @seq, session_index: 0, turn: turn,
                              event_type: "unit_lost", civ: civ, payload: payload)
  end
end
