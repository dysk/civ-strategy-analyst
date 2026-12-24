require "test_helper"

class DigestBuilderTest < ActiveSupport::TestCase
  LEKMOD_FIXTURES_ROOT = Rails.root.join("test/support/lekmod")

  setup do
    @game = Game.create!(
      name: "Digest Test Game", map_script: "TestMap", map_size: "SMALL",
      game_speed: "QUICK", max_turns: 40, start_era: "ERA_ANCIENT"
    )
    @seq = 0
    @rome = @game.players.create!(civ: "Rome", leader_name: "Augustus", human: true, handicap: "PRINCE")
    @greece = @game.players.create!(civ: "Greece", leader_name: "Alexander", human: false, handicap: "KING")
  end

  test "includes game settings and roster" do
    digest = DigestBuilder.new(@game).call

    assert_equal(
      { name: "Digest Test Game", map_script: "TestMap", map_size: "SMALL",
        game_speed: "QUICK", max_turns: 40, start_era: "ERA_ANCIENT", golden_age_base_turns: 6,
        map_width: nil, map_height: nil, map_width_estimated: false, early_game_deadline_turn: 100 },
      digest[:game]
    )

    assert_equal(
      [
        { civ: "Rome", leader_name: "Augustus", human: true, handicap: "PRINCE" },
        { civ: "Greece", leader_name: "Alexander", human: false, handicap: "KING" }
      ],
      digest[:roster]
    )
  end

  test "includes the resolved outcome, threading winner_civ and victory_type through" do
    snapshot("Rome", 10, score: 100, science: 20)

    digest = DigestBuilder.new(@game, winner_civ: "Rome", victory_type: "domination").call

    assert_equal(
      { winner_civ: "Rome", victory_type: "domination", in_progress: false, source: :declared },
      digest[:outcome]
    )
  end

  test "includes an early game boundary per civ" do
    event(nil, "tech_researched", 10, team: 1, civs: %w[Rome], tech: "TECH_METAL_CASTING")
    event("Rome", "building_constructed", 20, building: "BUILDING_UNIVERSITY", city: "Roma")
    snapshot("Greece", 40, score: 10)

    digest = DigestBuilder.new(@game).call

    assert_equal %w[Rome Greece], digest[:early_game].keys
    assert_equal 20, digest[:early_game]["Rome"][:end_turn]
    assert_equal :milestone, digest[:early_game]["Rome"][:reason]
    assert_equal :game_end, digest[:early_game]["Greece"][:reason]
  end

  test "includes opening strategy classification per civ" do
    event("Rome", "policy_branch_adopted", 11, branch: "POLICY_BRANCH_TRADITION")
    LekmodBranchPolicies::BRANCHES["POLICY_BRANCH_TRADITION"].each_with_index do |policy, index|
      event("Rome", "policy_adopted", 20 + index * 5, policy: policy)
    end

    digest = DigestBuilder.new(@game).call

    assert_equal %w[Rome Greece], digest[:opening_strategy].keys
    rome = digest[:opening_strategy]["Rome"]
    assert_equal "POLICY_BRANCH_TRADITION", rome[:branch]
    assert_equal 40, rome[:closed_opening][:finished_turn]
    assert_equal 29, rome[:closed_opening][:turns_to_close]
  end

  test "opening strategy is nil-shaped for a civ that never opened a policy branch" do
    digest = DigestBuilder.new(@game).call

    assert_nil digest[:opening_strategy]["Greece"][:branch]
    assert_nil digest[:opening_strategy]["Greece"][:closed_opening]
  end

  test "opening strategy per civ carries every checklist field" do
    digest = DigestBuilder.new(@game).call

    assert_equal(
      %i[branch closed_opening first_tech opening_scouts worker_raids bullied_workers
         national_college playstyle good_wonders workers_per_city unhappy_turns
         early_libraries universities caravans_to_capital gap_fillers],
      digest[:opening_strategy]["Rome"].keys
    )
  end

  test "opening strategy carries the gap fillers a civ took before its second branch" do
    { "POLICY_BRANCH_TRADITION" => 10, "POLICY_BRANCH_RATIONALISM" => 61 }.each do |branch, turn|
      event("Rome", "policy_branch_adopted", turn, branch: branch)
      LekmodBranchPolicies::BRANCHES[branch].each.with_index(1) { |policy, i| event("Rome", "policy_adopted", turn + i, policy: policy) }
    end
    event(nil, "era_entered", 40, civs: %w[Rome], era: "ERA_MEDIEVAL")
    event("Rome", "policy_branch_adopted", 50, branch: "POLICY_BRANCH_COMMERCE")
    event(nil, "era_entered", 60, civs: %w[Rome], era: "ERA_RENAISSANCE")

    gap_fillers = DigestBuilder.new(@game).call[:opening_strategy]["Rome"][:gap_fillers]

    assert_equal [ { turn: 50, name: "POLICY_BRANCH_COMMERCE" } ], gap_fillers[:fillers]
  end

  test "includes a pre-sorted final standings ranking by score" do
    snapshot("Rome", 10, score: 300)
    snapshot("Greece", 10, score: 500)

    digest = DigestBuilder.new(@game).call

    assert_equal %w[Greece Rome], digest[:standings]
  end

  test "summarizes metrics per civ at ~25-turn checkpoints, using the nearest prior snapshot" do
    snapshot("Rome", 10, score: 50, science: 5)
    snapshot("Rome", 20, score: 80, science: 10)
    snapshot("Rome", 30, score: 120, science: 15)
    snapshot("Rome", 40, score: 200, science: 25)

    digest = DigestBuilder.new(@game).call

    assert_equal(
      {
        25 => { "score" => 80, "science" => 10 },
        40 => { "score" => 200, "science" => 25 }
      },
      digest[:metrics]["Rome"]
    )
  end

  test "checkpoint metrics include the demographics and tourism scalars" do
    snapshot("Rome", 25, score: 80, production: 62, food: 18, gross_gold: 45, plots: 87,
      tourism: 120, civs_influential_on: 1)

    digest = DigestBuilder.new(@game).call

    rome_checkpoint = digest[:metrics]["Rome"][25]
    assert_equal 62, rome_checkpoint["production"]
    assert_equal 18, rome_checkpoint["food"]
    assert_equal 45, rome_checkpoint["gross_gold"]
    assert_equal 87, rome_checkpoint["plots"]
    assert_equal 120, rome_checkpoint["tourism"]
    assert_equal 1, rome_checkpoint["civs_influential_on"]
  end

  test "adds tech/policy cost multipliers per checkpoint, derived from cities beyond the capital" do
    snapshot("Rome", 25, score: 80, cities: 4)
    snapshot("Greece", 25, score: 60, cities: 1)

    digest = DigestBuilder.new(@game).call

    rome_checkpoint = digest[:metrics]["Rome"][25]
    assert_equal 4, rome_checkpoint["cities"]
    assert_equal 1.15, rome_checkpoint["tech_cost_multiplier"]
    assert_equal 1.3, rome_checkpoint["policy_cost_multiplier"]

    greece_checkpoint = digest[:metrics]["Greece"][25]
    assert_equal 1.0, greece_checkpoint["tech_cost_multiplier"]
    assert_equal 1.0, greece_checkpoint["policy_cost_multiplier"]
  end

  test "lowers the per-city cost on a large map" do
    @game.update!(map_size: "WORLDSIZE_LARGE")
    snapshot("Rome", 25, score: 80, cities: 5)

    rome_checkpoint = DigestBuilder.new(@game).call[:metrics]["Rome"][25]

    assert_equal 1.15, rome_checkpoint["tech_cost_multiplier"]
    assert_equal 1.3, rome_checkpoint["policy_cost_multiplier"]
  end

  test "never drops the cost multiplier below 1.0 when a civ has no cities" do
    snapshot("Rome", 25, score: 80, cities: 0)

    digest = DigestBuilder.new(@game).call

    rome_checkpoint = digest[:metrics]["Rome"][25]
    assert_equal 1.0, rome_checkpoint["tech_cost_multiplier"]
    assert_equal 1.0, rome_checkpoint["policy_cost_multiplier"]
  end

  test "adds army power and the power each unit averages per checkpoint" do
    snapshot("Rome", 25, score: 80, military_might: 1300, military_units: 10, gold: 900)

    checkpoint = DigestBuilder.new(@game).call[:metrics]["Rome"][25]
    assert_equal 1000, checkpoint["army_power"]
    assert_equal 100.0, checkpoint["power_per_unit"]
  end

  test "omits power per unit for a civilization fielding no military units" do
    snapshot("Rome", 25, score: 80, military_might: 0, military_units: 0, gold: 0)

    refute DigestBuilder.new(@game).call[:metrics]["Rome"][25].key?("power_per_unit")
  end

  test "omits army power when a checkpoint carries no treasury to divide out" do
    snapshot("Rome", 25, score: 80, military_might: 1000, military_units: 8)

    checkpoint = DigestBuilder.new(@game).call[:metrics]["Rome"][25]
    refute checkpoint.key?("army_power")
    refute checkpoint.key?("power_per_unit")
  end

  test "omits cost multipliers when a checkpoint has no city count" do
    snapshot("Rome", 25, score: 80)

    digest = DigestBuilder.new(@game).call

    refute digest[:metrics]["Rome"][25].key?("tech_cost_multiplier")
    refute digest[:metrics]["Rome"][25].key?("policy_cost_multiplier")
  end

  test "includes per-civ timelines from PlayerTimeline" do
    event("Rome", "city_founded", 1, city: "Roma", x: 1, y: 1)

    digest = DigestBuilder.new(@game).call

    assert_equal(
      [ { turn: 1, city: "Roma", action: :founded } ],
      digest[:timelines]["Rome"][:cities]
    )
    assert_equal [], digest[:timelines]["Greece"][:cities]
  end

  test "great_people_profile splits permanent, one-off and unresolved at the midpoint of the game as played" do
    snapshot("Rome", 40, score: 10) # last logged turn 40, so the midpoint sits at 20

    event("Rome", "great_person_expended", 15, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 15, improvement: "IMPROVEMENT_ACADEMY", x: 1, y: 1)
    event("Rome", "great_person_expended", 25, great_person: "UNIT_SCIENTIST")
    event("Rome", "great_person_expended", 30, great_person: "UNIT_WRITER")

    digest = DigestBuilder.new(@game).call
    profile = digest[:timelines]["Rome"][:great_people_profile]

    assert_equal({ scientist: 2, writer: 1 }, profile[:by_kind])
    assert_equal({ early: 1, late: 0 }, profile[:permanent])
    assert_equal({ early: 0, late: 1 }, profile[:one_off])
    assert_equal({ early: 0, late: 1 }, profile[:unresolved])
  end

  # A great work is a permanent yield that never touches a tile, which the
  # old planted-against-instant split counted as consumption.
  test "great_people_profile counts an artist's great work as permanent yield" do
    snapshot("Rome", 40, score: 10)

    event("Rome", "great_person_expended", 15, great_person: "UNIT_ARTIST")

    profile = DigestBuilder.new(@game).call[:timelines]["Rome"][:great_people_profile]

    assert_equal({ early: 1, late: 0 }, profile[:permanent])
  end

  # A founded religion's beliefs pay in every follower city for the rest of
  # the game, so the prophet who founded it is invested, not spent.
  test "great_people_profile counts a prophet's religion founding as permanent yield" do
    snapshot("Rome", 40, score: 10)

    event("Rome", "great_person_expended", 15, great_person: "UNIT_PROPHET")
    event("Rome", "religion_founded", 15, religion: "RELIGION_X", beliefs: [ "BELIEF_X" ])

    profile = DigestBuilder.new(@game).call[:timelines]["Rome"][:great_people_profile]

    assert_equal({ early: 1, late: 0 }, profile[:permanent])
  end

  test "great_people_profile counts an artist's golden age as a one-off" do
    snapshot("Rome", 40, score: 10)

    event("Rome", "great_person_expended", 15, great_person: "UNIT_ARTIST")
    event("Rome", "golden_age_started", 15)

    profile = DigestBuilder.new(@game).call[:timelines]["Rome"][:great_people_profile]

    assert_equal({ early: 1, late: 0 }, profile[:one_off])
  end

  test "great_people_profile keys a great person the catalogue doesn't know by its own id" do
    snapshot("Rome", 40, score: 10)

    event("Rome", "great_person_expended", 15, great_person: "UNIT_SOMETHING_NEW")

    profile = DigestBuilder.new(@game).call[:timelines]["Rome"][:great_people_profile]

    assert_equal({ "UNIT_SOMETHING_NEW" => 1 }, profile[:by_kind])
  end

  test "great_people_profile is empty-shaped for a civ with no great-person activity" do
    digest = DigestBuilder.new(@game).call

    assert_equal(
      { by_kind: {}, permanent: { early: 0, late: 0 }, one_off: { early: 0, late: 0 },
        unresolved: { early: 0, late: 0 } },
      digest[:timelines]["Greece"][:great_people_profile]
    )
  end

  # A golden age scales by GoldenAgePercent, not by the pace of turns, so
  # the prompt reads the length instead of deriving it from the speed.
  test "the game section carries how long an artist's golden age runs at this speed" do
    assert_equal 6, DigestBuilder.new(@game).call[:game][:golden_age_base_turns]
  end

  test "flags a map width it had to infer from the plots" do
    event("Rome", "city_founded", 1, city: "Roma", x: 45, y: 10)

    digest = DigestBuilder.new(@game).call

    assert_equal({ map_width: 46, map_width_estimated: true }, digest[:game].slice(:map_width, :map_width_estimated))
  end

  test "reports the map height, so a capital's latitude can be placed" do
    @game.update!(map_height: 36)

    assert_equal 36, DigestBuilder.new(@game).call[:game][:map_height]
  end

  test "includes per-civ empire geometry from EmpireGeometry" do
    @game.update!(map_width: 46)
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    event("Rome", "city_founded", 5, city: "Ostia", x: 14, y: 10)

    digest = DigestBuilder.new(@game).call

    assert_equal(
      { turn: 5, cities: 2, span: 4, mean_spacing: 4.0, elongation: 1.0 },
      digest[:timelines]["Rome"][:geometry].last
    )
  end

  test "includes per-civ city count mismatches from EmpireGeometry" do
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    snapshot("Rome", 20, cities: 0)

    digest = DigestBuilder.new(@game).call

    assert_equal(
      [ { turn: 20, counted: 1, reported: 0 } ],
      digest[:timelines]["Rome"][:city_count_mismatches]
    )
  end

  test "includes the distance and bearing between every pair of capitals" do
    @game.update!(map_width: 46)
    event("Rome", "city_founded", 0, city: "Roma", x: 10, y: 10)
    event("Greece", "city_founded", 0, city: "Athens", x: 16, y: 10)

    proximity = DigestBuilder.new(@game).call[:capital_proximity]

    assert_equal "Roma", proximity[:capitals]["Rome"][:city]
    assert_equal [ { civs: %w[Rome Greece], distance: 6, bearing: "E", met_turn: nil } ], proximity[:distances]
  end

  test "includes who holds the ground between neighbouring capitals" do
    @game.update!(map_script: "Pangaea")
    event("Rome", "city_founded", 0, city: "Roma", x: 10, y: 20)
    event("Greece", "city_founded", 0, city: "Athenai", x: 27, y: 20)
    event("Rome", "city_founded", 30, city: "Ostia", x: 18, y: 20)

    buffer_cities = DigestBuilder.new(@game).call[:buffer_cities]

    assert_equal true, buffer_cities[:applicable]
    assert_equal "Ostia", buffer_cities[:pairs].sole[:buffers]["Rome"][:city]
  end

  test "says a map was never examined rather than leaving buffer cities out" do
    assert_equal(
      { applicable: false, reason: :map_not_pangaea },
      DigestBuilder.new(@game).call[:buffer_cities]
    )
  end

  test "includes key moments from KeyMomentDetector, keyed by heuristic" do
    event(nil, "war_declared", 10, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])

    digest = DigestBuilder.new(@game).call

    assert_equal 1, digest[:key_moments][:wars].size
    assert_equal 10, digest[:key_moments][:wars].first[:turn]
    assert_includes digest[:key_moments].keys, :buffer_city_losses
    assert_includes digest[:key_moments].keys, :leader_changes
    assert_includes digest[:key_moments].keys, :era_leads
    assert_includes digest[:key_moments].keys, :religion_foundings
    assert_includes digest[:key_moments].keys, :army_power_swings
    assert_includes digest[:key_moments].keys, :snowballs_score
    assert_includes digest[:key_moments].keys, :snowballs_population
    assert_includes digest[:key_moments].keys, :snowballs_science
    assert_includes digest[:key_moments].keys, :snowballs_culture
    assert_includes digest[:key_moments].keys, :snowballs_production
    assert_includes digest[:key_moments].keys, :snowballs_faith
    assert_includes digest[:key_moments].keys, :snowballs_gold_per_turn
    assert_includes digest[:key_moments].keys, :snowballs_food
    assert_includes digest[:key_moments].keys, :happiness_swings
    assert_includes digest[:key_moments].keys, :unhappiness_periods
    assert_includes digest[:key_moments].keys, :pantheon_foundings
    assert_includes digest[:key_moments].keys, :religion_enhancements
    assert_includes digest[:key_moments].keys, :reformations
    assert_includes digest[:key_moments].keys, :ideology_unlocks
    assert_includes digest[:key_moments].keys, :policy_branch_completions
    assert_includes digest[:key_moments].keys, :nuclear_detonations
    assert_includes digest[:key_moments].keys, :city_state_ally_takeovers
    assert_includes digest[:key_moments].keys, :influence_level_reached
    assert_includes digest[:key_moments].keys, :cultural_victory_imminent
    assert_includes digest[:key_moments].keys, :united_nations_formed
    assert_includes digest[:key_moments].keys, :diplomatic_victory_imminent
    assert_includes digest[:key_moments].keys, :capital_control_changes
    assert_includes digest[:key_moments].keys, :apollo_completions
    assert_includes digest[:key_moments].keys, :spaceship_part_assemblies
    assert_includes digest[:key_moments].keys, :science_victory_imminent
    assert_includes digest[:key_moments].keys, :city_state_conquered
    assert_includes digest[:key_moments].keys, :research_rushes
    assert_includes digest[:key_moments].keys, :great_people_first_of_kind
  end

  test "key moments leave out what another digest key already carries" do
    digest = DigestBuilder.new(@game).call

    assert_empty digest[:key_moments].keys & %i[
      wonder_races wonder_races_lost policy_branch_adoptions great_people_lost
      congress_host_changes resolutions_passed ideology_adoptions tenet_adoptions
    ]
  end

  test "timelines leave wars and religion to the key moments" do
    digest = DigestBuilder.new(@game).call

    assert_empty digest[:timelines]["Rome"].keys & %i[wars religion]
  end

  test "a war key moment carries the ties standing between the two sides when it was declared" do
    event("Rome", "embassy_established", 6, other_civ: "Greece")
    event("Greece", "embassy_established", 6, other_civ: "Rome")
    event(nil, "war_declared", 10, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])

    war = DigestBuilder.new(@game).call[:key_moments][:wars].sole

    assert_equal(
      [ { type: "embassy", from_turn: 6, to_turn: 10, civs: %w[Rome Greece] } ],
      war[:ties_at_declaration]
    )
  end

  # A war's theatre says where it was fought and never when.
  test "key moments date and place a battle, and name who inflicted its losses" do
    event("Greece", "city_founded", 1, city: "Athens", x: 10, y: 10)
    8.times { event("Greece", "unit_created", 1, unit: "UNIT_SPEARMAN") }
    2.times { fell("Greece", 40, cause: "killed", killer: "Rome", confidence: "confirmed") }
    fell("Greece", 43, cause: "killed", killer: "Barbarians", confidence: "inferred")

    assert_equal({ type: :battle, city: "Athens", turn: 40, from_turn: 40, to_turn: 43,
                   losses: { "Greece" => 3 }, attackers: { "Greece" => { "Rome" => 2 } }, scale: :decisive },
                 DigestBuilder.new(@game).call[:key_moments][:battles].sole)
  end

  # Nobody can say whether such a cluster was one fight, or whom it was against.
  test "key moments leave out a battle in which the record names no killer" do
    event("Greece", "city_founded", 1, city: "Athens", x: 10, y: 10)
    3.times { fell("Greece", 40, cause: "killed", killer: "Barbarians", confidence: "inferred") }

    assert_equal [], DigestBuilder.new(@game).call[:key_moments][:battles]
  end

  test "a city-state timeline keeps only friendship when the alliance spans carry the rest" do
    event(nil, "city_state_snapshot", 5, city_state: "Geneva",
          relations: [ { "civ" => "Rome", "influence" => 10, "per_turn" => -1.0 } ])
    event("Rome", "city_state_friendship_changed", 6, city_state: "Geneva", friends: true, old_friendship: 20, new_friendship: 35)
    event("Rome", "city_state_alliance_changed", 8, city_state: "Geneva", allied: true, old_friendship: 50, new_friendship: 65)
    event(nil, "city_state_ally_changed", 8, city_state: "Geneva", old_ally: nil, new_ally: "Rome")

    timeline = DigestBuilder.new(@game).call[:timelines]["Rome"][:city_states]

    assert_equal [ :friendship_changed ], timeline.map { |entry| entry[:type] }
  end

  test "a city-state timeline keeps its alliances when the log carries no city-state snapshots" do
    event("Rome", "city_state_friendship_changed", 6, city_state: "Geneva", friends: true, old_friendship: 20, new_friendship: 35)
    event(nil, "city_state_ally_changed", 8, city_state: "Geneva", old_ally: nil, new_ally: "Rome")

    timeline = DigestBuilder.new(@game).call[:timelines]["Rome"][:city_states]

    assert_equal %i[friendship_changed ally_gained], timeline.map { |entry| entry[:type] }
  end

  test "early game names neither the civ nor the deadline the game settings already carry" do
    digest = DigestBuilder.new(@game).call

    assert_empty digest[:early_game]["Rome"].keys & %i[civ deadline_turn]
  end

  test "opening strategy names the branch once, at its top level" do
    event("Rome", "policy_branch_adopted", 11, branch: "POLICY_BRANCH_TRADITION")

    rome = DigestBuilder.new(@game).call[:opening_strategy]["Rome"]

    assert_equal [ nil, nil ], [ rome[:playstyle][:branch], rome[:closed_opening][:branch] ]
  end

  test "carries the contested wonder races in full" do
    (6..9).each do |t|
      event("Greece", "city_snapshot", t, city: "Athens", producing: "BUILDING_LOUVRE",
            producing_kind: "wonder", production_stored: 40 * t, production_turns_left: 12 - t)
      event("Rome", "city_snapshot", t, city: "Rome", producing: "BUILDING_LOUVRE",
            producing_kind: "wonder", production_stored: 60 * t, production_turns_left: 10 - t)
    end
    event("Rome", "building_constructed", 10, building: "BUILDING_LOUVRE", city: "Rome", wonder: "world")

    races = DigestBuilder.new(@game).call[:wonder_races]

    assert_equal 1, races.size
    assert_equal "BUILDING_LOUVRE", races.first[:wonder]
    assert_equal "Greece", races.first[:contenders].sole[:civ]
  end

  test "a contender that lost a wonder race carries how close the race was" do
    (6..9).each do |t|
      event("Greece", "city_snapshot", t, city: "Athens", producing: "BUILDING_LOUVRE",
            producing_kind: "wonder", production_stored: 40 * t, production_turns_left: 12 - t)
      event("Rome", "city_snapshot", t, city: "Rome", producing: "BUILDING_LOUVRE",
            producing_kind: "wonder", production_stored: 60 * t, production_turns_left: 10 - t)
    end
    event("Rome", "building_constructed", 10, building: "BUILDING_LOUVRE", city: "Rome", wonder: "world")

    contender = DigestBuilder.new(@game).call[:wonder_races].sole[:contenders].sole

    assert_equal :close, contender[:scale]
  end

  test "carries espionage per civ" do
    event("Rome", "spy_created", 5, spy: "ROME_1", agent: 1)
    event("Rome", "spy_moved", 6, spy: "ROME_1", agent: 1, city: "Athenai", city_civ: "Greece",
          state: "travelling")
    event("Rome", "spy_mission_completed", 14, spy: "ROME_1", agent: 1, city: "Athenai",
          city_civ: "Greece", state: "gathering_intel")

    espionage = DigestBuilder.new(@game).call[:espionage]

    assert_equal %w[Rome Greece], espionage[:by_civ].keys
    assert_equal 1, espionage[:by_civ]["Rome"][:capacity][:created]
    assert_equal [ :tech_theft ], espionage[:by_civ]["Rome"][:missions].map { |m| m[:kind] }
    assert_equal [ "Athenai" ], espionage[:tenures].map { |t| t[:city] }
    assert_empty espionage[:coups]
  end

  test "espionage degrades to inapplicable when the log carries no spy record" do
    assert_equal({ applicable: false, reason: :no_spy_events },
                 DigestBuilder.new(@game).call[:espionage])
  end

  test "wonder_races degrades to inapplicable when the log carries no city snapshots" do
    assert_equal({ applicable: false, reason: :no_city_snapshots },
                 DigestBuilder.new(@game).call[:wonder_races])
  end

  test "includes a cultural-standing matrix per civ from the latest known influence data" do
    snapshot("Rome", 10, influence: [ { "civ" => "Greece", "points" => 100, "level" => "INFLUENCE_LEVEL_FAMILIAR", "trend" => "INFLUENCE_TREND_RISING" } ])
    snapshot("Rome", 20, influence: [ { "civ" => "Greece", "points" => 320, "level" => "INFLUENCE_LEVEL_INFLUENTIAL", "trend" => "INFLUENCE_TREND_RISING" } ])

    digest = DigestBuilder.new(@game).call

    assert_equal(
      { "Greece" => { points: 320, level: "INFLUENCE_LEVEL_INFLUENTIAL", trend: "INFLUENCE_TREND_RISING" } },
      digest[:cultural]["Rome"]
    )
  end

  test "cultural matrix is empty for a civ with no influence data" do
    digest = DigestBuilder.new(@game).call

    assert_equal({}, digest[:cultural]["Rome"])
  end

  test "includes World Congress host history and the latest votes needed" do
    congress_snapshot(10, host: "Rome", delegates: [], votes_needed: 12)
    congress_snapshot(40, host: "Greece", delegates: [], votes_needed: 14)

    digest = DigestBuilder.new(@game).call

    assert_equal(
      [ { turn: 10, host: "Rome" }, { turn: 40, host: "Greece" } ],
      digest[:congress][:host_history]
    )
    assert_equal 14, digest[:congress][:votes_needed]
  end

  test "samples each civ's delegate votes and core votes at ~25-turn checkpoints" do
    congress_snapshot(10, host: "Rome", delegates: [ { "civ" => "Rome", "votes" => 3, "core_votes" => 2 } ], votes_needed: 12)
    congress_snapshot(30, host: "Rome", delegates: [ { "civ" => "Rome", "votes" => 5, "core_votes" => 2 } ], votes_needed: 12)

    digest = DigestBuilder.new(@game).call

    assert_equal(
      { votes: { 25 => 3, 30 => 5 }, core_votes: { 25 => 2, 30 => 2 } },
      digest[:congress][:delegates_by_civ]["Rome"]
    )
  end

  test "includes city-state traits and, per civ, the attribution split behind its standing" do
    event(nil, "session_started", 0, city_states: [ { "civ" => "Ljubljana", "trait" => "MINOR_TRAIT_CULTURED" } ])
    event(nil, "city_state_snapshot", 10, city_state: "Ljubljana",
          relations: [ { "civ" => "Rome", "influence" => 20, "per_turn" => 2.0 } ])
    event(nil, "city_state_snapshot", 60, city_state: "Ljubljana",
          relations: [ { "civ" => "Rome", "influence" => 100, "per_turn" => -1.0 } ])

    digest = DigestBuilder.new(@game).call

    assert_equal true, digest[:city_states][:applicable]
    assert_equal(
      [ { city_state: "Ljubljana", trait: "MINOR_TRAIT_CULTURED", personality: nil, unique_unit: nil } ],
      digest[:city_states][:traits]
    )
    assert_equal 80, digest[:city_states][:by_civ]["Rome"][:attribution]["Ljubljana"][:gain]
  end

  test "leaves a civ's city-state attribution empty for a city-state it has no relation with" do
    event(nil, "session_started", 0, city_states: [ { "civ" => "Ljubljana" } ])
    event(nil, "city_state_snapshot", 10, city_state: "Ljubljana",
          relations: [ { "civ" => "Rome", "influence" => 20, "per_turn" => 2.0 } ])

    digest = DigestBuilder.new(@game).call

    assert_empty digest[:city_states][:by_civ]["Greece"][:attribution]
  end

  test "reports the city-states a civ has held allied, as spans" do
    event(nil, "session_started", 0, city_states: [ { "civ" => "Ljubljana" } ])
    event(nil, "city_state_snapshot", 90, city_state: "Ljubljana", relations: [])
    event(nil, "city_state_ally_changed", 98, city_state: "Ljubljana", new_ally: "Rome")

    digest = DigestBuilder.new(@game).call

    assert_equal(
      [ { city_state: "Ljubljana", from_turn: 98, until_turn: nil, origin: :event } ],
      digest[:city_states][:by_civ]["Rome"][:alliances]
    )
  end

  test "city_states degrades to inapplicable when the log carries no city-state snapshots" do
    assert_equal({ applicable: false, reason: :no_city_state_snapshots }, DigestBuilder.new(@game).call[:city_states])
  end

  test "includes the diplomatic ties standing between a pair of civs, omitting pairs with none" do
    event("Rome", "embassy_established", 6, other_civ: "Greece")
    event("Greece", "embassy_established", 6, other_civ: "Rome")

    digest = DigestBuilder.new(@game).call

    assert_equal true, digest[:diplomatic_ties][:applicable]
    assert_equal(
      [ { civs: [ "Rome", "Greece" ], spans: [ { type: "embassy", from_turn: 6, to_turn: nil } ] } ],
      digest[:diplomatic_ties][:pairs]
    )
  end

  test "diplomatic_ties degrades to inapplicable when the log carries no tie events" do
    assert_equal({ applicable: false, reason: :no_tie_events }, DigestBuilder.new(@game).call[:diplomatic_ties])
  end

  test "includes each civ's trade routes split by destination, and the game's one-sided routes" do
    event("Rome", "trade_route_established", 10,
      from_city: "Rome", to_city: "Ostia", to_civ: "Rome", type: "food", turns_left: 15)
    event("Rome", "trade_route_established", 20,
      from_city: "Rome", to_city: "Athens", to_civ: "Greece", type: "international",
      turns_left: 15, from_gold: 3, to_gold: 1, to_science: 5)

    digest = DigestBuilder.new(@game).call

    assert_equal true, digest[:trade_routes][:applicable]
    assert_equal({ own: { food: 1 }, city_state: 0, major: 1 }, digest[:trade_routes][:by_civ]["Rome"][:by_destination])
    assert_equal(
      { 25 => { count: 1, flagged: true }, 35 => { count: 0, flagged: false } },
      digest[:trade_routes][:by_civ]["Rome"][:concurrency]
    )
    assert_equal(
      [ { civ: "Rome", other_civ: "Greece", from_city: "Rome", to_city: "Athens",
          turn: 20, yield: "science", civ_value: 0, other_civ_value: 5 } ],
      digest[:trade_routes][:one_sided]
    )
  end

  test "trade_routes degrades to inapplicable when the log carries no trade route events" do
    assert_equal({ applicable: false, reason: :no_trade_route_events }, DigestBuilder.new(@game).call[:trade_routes])
  end

  test "carries each civ's religious holds and inferred missionary/inquisitor uses" do
    event("Rome", "city_converted", 50, city: "Roma", religion: "RELIGION_CATHOLICISM")
    event("Rome", "unit_lost", 60, unit: "UNIT_MISSIONARY", city: "Roma")
    event("Rome", "unit_lost", 70, unit: "UNIT_INQUISITOR", killed_by: "Greece")

    religion = DigestBuilder.new(@game).call[:religion]

    assert_equal true, religion[:applicable]
    assert_equal %w[Rome Greece], religion[:by_civ].keys
    assert_equal [ "RELIGION_CATHOLICISM" ], religion[:by_civ]["Rome"][:holds].map { |h| h[:religion] }
    assert_equal [ 60 ], religion[:by_civ]["Rome"][:missionary_uses].map { |u| u[:turn] }
    assert_empty religion[:by_civ]["Rome"][:inquisitor_uses]
    assert_empty religion[:by_civ]["Greece"][:holds]
  end

  test "religion degrades to inapplicable when the log carries no city_converted" do
    assert_equal({ applicable: false, reason: :no_conversions }, DigestBuilder.new(@game).call[:religion])
  end

  test "includes each civ's yield attribution, sampled at checkpoints" do
    snapshot("Rome", 10, science: 30, yield_sources: { "science" => { "cities" => 30 } })
    snapshot("Rome", 30, science: 36, yield_sources: { "science" => { "cities" => 35 } })

    digest = DigestBuilder.new(@game).call

    assert_equal true, digest[:yield_attribution][:applicable]
    assert_equal(
      {
        25 => { total: 30, sources: { cities: 30 }, shortfall: 0 },
        30 => { total: 36, sources: { cities: 35 }, shortfall: 1 }
      },
      digest[:yield_attribution][:by_civ]["Rome"]["science"]
    )
  end

  test "omits a yield with no source data from a civ's yield attribution" do
    snapshot("Rome", 10, science: 30, yield_sources: { "science" => { "cities" => 30 } })

    digest = DigestBuilder.new(@game).call

    assert_equal %w[science], digest[:yield_attribution][:by_civ]["Rome"].keys
  end

  test "yield_attribution degrades to inapplicable when the log carries no yield source data" do
    assert_equal({ applicable: false, reason: :no_yield_sources }, DigestBuilder.new(@game).call[:yield_attribution])
  end

  test "includes each civ's strategic resource deficits and which of its units are exposed" do
    event("Rome", "unit_created", 50, unit: "UNIT_HORSEMAN")
    snapshot("Rome", 81, resources: [ { "resource" => "RESOURCE_HORSE", "total" => 0, "used" => 1 } ])

    digest = lekmod_digest

    assert_equal true, digest[:resource_shortages][:applicable]
    assert_equal(
      [ { turn: 81, resource: "RESOURCE_HORSE", total: 0, used: 1,
          deficit_fraction: 1.0, penalty: -50, exposed_units: [ "UNIT_HORSEMAN" ] } ],
      digest[:resource_shortages][:by_civ]["Rome"]
    )
  end

  test "resource_shortages degrades to inapplicable when the log carries no resources data" do
    assert_equal({ applicable: false, reason: :no_resource_data }, DigestBuilder.new(@game).call[:resource_shortages])
  end

  test "includes matched resource swaps between majors and imports with no matching exporter" do
    snapshot("Rome", 19, resources: [ { "resource" => "RESOURCE_WINE", "total" => 1, "used" => 0, "import" => 1, "export" => 0 } ])
    snapshot("Greece", 19, resources: [ { "resource" => "RESOURCE_WINE", "total" => 2, "used" => 0, "import" => 0, "export" => 1 } ])
    snapshot("Rome", 61, resources: [ { "resource" => "RESOURCE_SILVER", "total" => 1, "used" => 0, "import" => 1, "export" => 0 } ])

    digest = DigestBuilder.new(@game).call

    assert_equal true, digest[:deals][:applicable]
    assert_equal(
      [ { resource: "RESOURCE_WINE", exporter: "Greece", importer: "Rome", from_turn: 19, to_turn: 19 } ],
      digest[:deals][:matches]
    )
    assert_equal(
      [ { civ: "Rome", resource: "RESOURCE_SILVER", turn: 61, amount: 1 } ],
      digest[:deals][:unattributed_imports]
    )
  end

  test "deals degrades to inapplicable when the log carries no resources data" do
    assert_equal({ applicable: false, reason: :no_resource_data }, DigestBuilder.new(@game).call[:deals])
  end

  test "includes raw resolution lifecycles, for the LLM to cross-reference against lekmod.resolutions" do
    event(nil, "resolution_proposed", 10, resolution: "RESOLUTION_WORLD_FAIR", proposer: "Rome", repeal: false)
    event(nil, "resolution_passed", 15, resolution: "RESOLUTION_WORLD_FAIR")

    digest = DigestBuilder.new(@game).call

    assert_equal(
      [ { resolution: "RESOLUTION_WORLD_FAIR", proposer: "Rome", repeal: false,
          proposed_turn: 10, outcome: :passed, outcome_turn: 15, repealed_turn: nil } ],
      digest[:congress][:resolutions]
    )
  end

  test "samples each civ's capitals held and spaceship state at ~25-turn checkpoints" do
    snapshot("Rome", 10, capitals: %w[Rome],
      spaceship: { "apollo" => 0, "booster" => 0, "cockpit" => 0, "stasis_chamber" => 0, "engine" => 0 })
    snapshot("Rome", 30, capitals: %w[Rome Greece],
      spaceship: { "apollo" => 1, "booster" => 1, "cockpit" => 0, "stasis_chamber" => 0, "engine" => 0 })

    digest = DigestBuilder.new(@game).call

    assert_equal({ 25 => 1, 30 => 2 }, digest[:victory_progress]["Rome"][:capitals_held])
    assert_equal(
      { "apollo" => 1, "booster" => 1, "cockpit" => 0, "stasis_chamber" => 0, "engine" => 0 },
      digest[:victory_progress]["Rome"][:spaceship][30]
    )
  end

  test "includes lekmod reference data resolved from the given version, for roster civs only" do
    @game.players.create!(civ: "Chile", leader_name: "Test Leader", human: true, handicap: "PRINCE")

    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_equal "1.5", digest[:lekmod][:version]
    assert_nil digest[:lekmod][:resolution_note]
    assert_equal [ "Chile" ], digest[:lekmod][:civilizations].keys
    assert_match(/v1\.5 text for Chile/, digest[:lekmod][:civilizations]["Chile"])
  end

  test "includes the LEKMOD entry for every policy adopted by any civ" do
    event("Rome", "policy_adopted", 5, policy: "POLICY_ARISTOCRACY")

    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_match(/\+15% Production towards Wonders/, digest[:lekmod][:policies]["POLICY_ARISTOCRACY"])
  end

  test "includes the LEKMOD entry for an adopted ideology tenet, matched by derived name" do
    event("Rome", "policy_adopted", 5, policy: "POLICY_ECONOMIC_UNION")

    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_match(/\+5% gold for each Trade Route/, digest[:lekmod][:policies]["POLICY_ECONOMIC_UNION"])
  end

  test "includes the LEKMOD entry for a belief founding a pantheon" do
    event("Rome", "pantheon_founded", 5, belief: "BELIEF_GOD_SEA", city: "Roma")

    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_match(/\+1 Faith and Culture from Fish/, digest[:lekmod][:beliefs]["BELIEF_GOD_SEA"])
  end

  test "includes the LEKMOD entries for beliefs chosen founding or enhancing a religion" do
    event("Rome", "religion_founded", 20, religion: "RELIGION_X", holy_city: "Roma", beliefs: [ "BELIEF_GOD_SEA" ])

    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_match(/\+1 Faith and Culture from Fish/, digest[:lekmod][:beliefs]["BELIEF_GOD_SEA"])
  end

  test "includes the LEKMOD display name for every resolution proposed in this game's Congress" do
    event(nil, "resolution_proposed", 20, resolution: "RESOLUTION_WORLDS_FAIR", proposer: "Rome", repeal: false)

    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_equal "World's Fair", digest[:lekmod][:resolutions]["RESOLUTION_WORLDS_FAIR"]
  end

  test "includes the full LEKMOD general rules text" do
    digest = DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call

    assert_match(/## World Wonders/, digest[:lekmod][:general_rules])
  end

  test "falls back to an empty lekmod block, with a note, when the game has no lekmod_version" do
    digest = DigestBuilder.new(@game).call

    assert_nil digest[:lekmod][:version]
    assert digest[:lekmod][:resolution_note].present?
    assert_equal({}, digest[:lekmod][:civilizations])
    assert_equal({}, digest[:lekmod][:policies])
    assert_equal({}, digest[:lekmod][:beliefs])
    assert_nil digest[:lekmod][:general_rules]
  end


  # The digest speaks in the game's ids, which say "UNIT_WWI_TANK" for a
  # thing every rulebook calls a Landship. The glossary is the bridge, and
  # it carries only what this game actually fielded.
  test "names every unit type the log mentions" do
    event("Rome", "unit_created", 10, unit: "UNIT_WWI_TANK", x: 1, y: 1)

    assert_equal({ "UNIT_WWI_TANK" => "Landship" }, lekmod_digest[:unit_names])
  end

  test "names both ends of an upgrade" do
    event("Rome", "unit_upgraded", 12, from: "UNIT_GATLINGGUN", to: "UNIT_WWI_TANK")

    assert_equal({ "UNIT_GATLINGGUN" => "Gatling Gun", "UNIT_WWI_TANK" => "Landship" },
                 lekmod_digest[:unit_names])
  end

  test "names nothing for a game that logged no units" do
    snapshot("Rome", 10, score: 100)

    assert_empty lekmod_digest[:unit_names]
  end

  # Same bridge as unit_names, for the id a spy_* event carries.
  test "names every spy the log ever located" do
    event("Rome", "spy_created", 5, spy: "TXT_KEY_SPY_NAME_INDIA_7", agent: 1)
    event("Rome", "spy_moved", 6, spy: "TXT_KEY_SPY_NAME_INDIA_7", agent: 1, city: "Athenai",
          city_civ: "Greece", state: "travelling")

    assert_equal({ "TXT_KEY_SPY_NAME_INDIA_7" => "Mukta" }, lekmod_digest[:spy_names])
  end

  test "names nothing for a game with no spy activity" do
    snapshot("Rome", 10, score: 100)

    assert_empty lekmod_digest[:spy_names]
  end

  test "carries what the barbarians cost each civilization, where the log attributes losses" do
    event(nil, "unit_killed", 30, killer: "Greece", victim: "Rome", unit: "UNIT_SPEARMAN")
    event("Rome", "unit_lost", 20, unit: "UNIT_WARRIOR", cause: "killed",
          killer: "Barbarians", confidence: "inferred")
    event("Rome", "unit_lost", 24, unit: "UNIT_WORKER", killed_by: "Barbarians",
          cause: "killed", killer: "Barbarians", confidence: "confirmed")

    raids = DigestBuilder.new(@game).call[:barbarian_losses]

    assert raids[:applicable]
    assert_equal({ losses: 2, loss_types: { "UNIT_WARRIOR" => 1, "UNIT_WORKER" => 1 },
                   turns: [ 20, 24 ], inferred: 1,
                   set_aside: { war_dead: 0, no_combat_record: 0 } }, raids[:by_civ]["Rome"])
  end

  test "sets aside a barbarian loss the combat record cannot vouch for" do
    event("Rome", "unit_lost", 20, unit: "UNIT_WARRIOR", cause: "killed",
          killer: "Barbarians", confidence: "inferred")

    raids = DigestBuilder.new(@game).call[:barbarian_losses]

    assert_equal({ losses: 0, loss_types: {}, turns: [], inferred: 0,
                   set_aside: { war_dead: 0, no_combat_record: 1 } }, raids[:by_civ]["Rome"])
  end

  test "says why there are no barbarian losses to carry on an unreconciled log" do
    event("Rome", "unit_lost", 24, unit: "UNIT_WORKER", killed_by: "Barbarians")

    assert_equal({ applicable: false, reason: :no_attributed_losses },
                 DigestBuilder.new(@game).call[:barbarian_losses])
  end

  private

  def lekmod_digest
    DigestBuilder.new(@game, lekmod_version: "1.5", lekmod_root: LEKMOD_FIXTURES_ROOT).call
  end

  def fell(civ, turn, **reconciled)
    event(civ, "unit_lost", turn, unit: "UNIT_SPEARMAN", x: 10, y: 10, **reconciled)
  end

  def snapshot(civ, turn, **metrics)
    @seq += 1
    payload = metrics.stringify_keys.merge("event" => "snapshot", "turn" => turn, "civ" => civ)
    @game.game_events.create!(
      seq: @seq, session_index: 0, turn: turn, event_type: "snapshot", civ: civ, payload: payload
    )
  end

  def congress_snapshot(turn, host:, delegates:, votes_needed:)
    @seq += 1
    payload = { "event" => "congress_snapshot", "turn" => turn, "host" => host,
                "delegates" => delegates, "votes_needed_for_diplo_victory" => votes_needed }
    @game.game_events.create!(seq: @seq, session_index: 0, turn: turn, event_type: "congress_snapshot", civ: nil, payload: payload)
  end

  def event(civ, event_type, turn, extra = {})
    @seq += 1
    payload = extra.stringify_keys.merge("event" => event_type, "turn" => turn)
    payload["civ"] = civ if civ
    @game.game_events.create!(
      seq: @seq, session_index: 0, turn: turn, event_type: event_type, civ: civ, payload: payload
    )
  end
end
