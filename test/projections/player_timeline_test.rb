require "test_helper"

class PlayerTimelineTest < ActiveSupport::TestCase
  setup do
    @game = Game.create!(name: "Timeline Test Game")
    @seq = 0
    @timeline = nil
  end

  test "cities lists founded, captured and lost with turns" do
    event("Rome", "city_founded", 1, city: "Roma", x: 1, y: 1)
    event(nil, "city_captured", 10, city: "Athens", old_owner: "Greece", new_owner: "Rome")
    event(nil, "city_captured", 15, city: "Roma", old_owner: "Rome", new_owner: "Carthage")

    cities = timeline.cities("Rome")

    assert_equal(
      [
        { turn: 1, city: "Roma", action: :founded },
        { turn: 10, city: "Athens", action: :captured, from: "Greece", conquest: nil, valuation: nil },
        { turn: 15, city: "Roma", action: :lost, to: "Carthage", conquest: nil, valuation: nil }
      ],
      cities
    )
  end

  test "cities records a city handed over without a fight as no conquest" do
    event(nil, "city_captured", 10, city: "Athens", old_owner: "Greece", new_owner: "Rome", conquest: false)

    assert_equal(
      [ { turn: 10, city: "Athens", action: :captured, from: "Greece", conquest: false, valuation: nil } ],
      timeline.cities("Rome")
    )
  end

  test "a captured city carries what it was worth to the empire that lost it" do
    city_snapshot("Iroquois", 151, "Onondaga", population: 18, buildings: 18, yield_science: 54)
    city_snapshot("Iroquois", 151, "Cattaraugus", population: 6, buildings: 6, yield_science: 6)
    city_snapshot("India", 153, "Onondaga", population: 9, buildings: 10, yield_science: 0)
    event(nil, "city_captured", 152, city: "Onondaga", old_owner: "Iroquois", new_owner: "India", conquest: true)

    valuation = timeline.cities("India").find { |c| c[:city] == "Onondaga" }[:valuation]

    assert_in_delta 0.9, valuation[:value][:science_share], 0.001
    assert_equal 1, valuation[:value][:population_rank]
    assert_equal({ population: 18, buildings: 18 }, valuation[:before])
    assert_equal({ population: 9, buildings: 10 }, valuation[:after])
  end

  test "the same valuation reaches the losing civ's timeline" do
    city_snapshot("Iroquois", 151, "Onondaga", population: 18, buildings: 18)
    city_snapshot("India", 153, "Onondaga", population: 9, buildings: 10)
    event(nil, "city_captured", 152, city: "Onondaga", old_owner: "Iroquois", new_owner: "India", conquest: true)

    lost = timeline.cities("Iroquois").find { |c| c[:city] == "Onondaga" }

    assert_equal :lost, lost[:action]
    assert_equal({ population: 18, buildings: 18 }, lost[:valuation][:before])
  end

  test "valuation observes the resistance that followed, capture turn through its end" do
    event(nil, "city_captured", 152, city: "Onondaga", old_owner: "Iroquois", new_owner: "India", conquest: true)
    city_snapshot("India", 152, "Onondaga", population: 9, buildings: 10, resistance_turns: 3, puppet: true)
    city_snapshot("India", 153, "Onondaga", population: 9, buildings: 10, resistance_turns: 2, puppet: true)
    city_snapshot("India", 154, "Onondaga", population: 10, buildings: 10, resistance_turns: 0, puppet: true)
    city_snapshot("India", 160, "Onondaga", population: 15, buildings: 12, resistance_turns: 0, puppet: true)

    resistance = timeline.cities("India").find { |c| c[:city] == "Onondaga" }[:valuation][:resistance]

    assert_equal [ 152, 153, 154 ], resistance.map { |r| r[:turn] }
    assert_equal [ 3, 2, 0 ], resistance.map { |r| r[:resistance_turns] }
    assert(resistance.all? { |r| r[:puppet] })
  end

  test "valuation names the captor's cultural standing over the former owner at the capture turn" do
    city_snapshot("Iroquois", 151, "Onondaga", population: 18)
    event(nil, "city_captured", 152, city: "Onondaga", old_owner: "Iroquois", new_owner: "India", conquest: true)
    snapshot_with_influence("India", 150, "Iroquois", points: 60, trend: "INFLUENCE_TREND_RISING")
    snapshot_with_influence("India", 155, "Iroquois", points: 90, trend: "INFLUENCE_TREND_RISING")

    influence = timeline.cities("India").find { |c| c[:city] == "Onondaga" }[:valuation][:captor_influence]

    assert_equal 60, influence[:points]
    assert_equal "INFLUENCE_TREND_RISING", influence[:trend]
  end

  test "a city handed over by diplomacy is still valued, and saw no resistance" do
    city_snapshot("Greece", 20, "Athens", population: 10, buildings: 8)
    event(nil, "city_captured", 21, city: "Athens", old_owner: "Greece", new_owner: "Rome", conquest: false)

    captured = timeline.cities("Rome").find { |c| c[:city] == "Athens" }

    assert_equal false, captured[:conquest]
    assert_equal({ population: 10, buildings: 8 }, captured[:valuation][:before])
    assert_empty captured[:valuation][:resistance]
  end

  test "cities carries no valuation when the log has no city snapshot" do
    event(nil, "city_captured", 10, city: "Athens", old_owner: "Greece", new_owner: "Rome")

    assert_nil timeline.cities("Rome").first[:valuation]
    assert_nil timeline.cities("Greece").first[:valuation]
  end

  test "founded cities carry no valuation key" do
    city_snapshot("Rome", 5, "Roma", population: 3)
    event("Rome", "city_founded", 1, city: "Roma", x: 1, y: 1)

    founded = timeline.cities("Rome").first

    assert_equal :founded, founded[:action]
    assert_not founded.key?(:valuation)
  end

  test "techs combines team research and goody hut techs for a civ" do
    event(nil, "tech_researched", 5, team: 1, civs: %w[Rome Egypt], tech: "TECH_POTTERY")
    event(nil, "tech_researched", 8, team: 2, civs: %w[Greece], tech: "TECH_BRONZE_WORKING")
    event("Rome", "tech_from_ruins", 6, tech: "TECH_WRITING")

    techs = timeline.techs("Rome")

    assert_equal(
      [
        { turn: 5, tech: "TECH_POTTERY", source: :research },
        { turn: 6, tech: "TECH_WRITING", source: :ruins }
      ],
      techs
    )
  end

  test "policies combines adopted policies and branch unlocks/adoptions" do
    event("Rome", "policy_branch_unlocked", 20, branch: "POLICY_BRANCH_HONOR")
    event("Rome", "policy_adopted", 21, policy: "POLICY_WARRIOR_CODE")
    event("Rome", "policy_branch_adopted", 25, branch: "POLICY_BRANCH_HONOR")
    event("Greece", "policy_adopted", 22, policy: "POLICY_LEGALISM")

    policies = timeline.policies("Rome")

    assert_equal(
      [
        { turn: 20, type: :branch_unlocked, name: "POLICY_BRANCH_HONOR" },
        { turn: 21, type: :policy_adopted, name: "POLICY_WARRIOR_CODE" },
        { turn: 25, type: :branch_adopted, name: "POLICY_BRANCH_HONOR" }
      ],
      policies
    )
  end

  test "religion tracks pantheon through reformation" do
    event("Rome", "pantheon_founded", 10, city: "Roma", belief: "BELIEF_GODDESS_OF_HARVEST")
    event("Rome", "religion_founded", 30, holy_city: "Roma", religion: "RELIGION_POLYTHEISM", beliefs: [ "BELIEF_X" ])
    event("Rome", "religion_enhanced", 60, religion: "RELIGION_POLYTHEISM", beliefs: [ "BELIEF_Y" ])
    event("Rome", "reformation_added", 90, religion: "RELIGION_POLYTHEISM", belief: "BELIEF_Z")

    religion = timeline.religion("Rome")

    assert_equal(
      [
        { turn: 10, type: :pantheon_founded, city: "Roma", belief: "BELIEF_GODDESS_OF_HARVEST" },
        { turn: 30, type: :religion_founded, holy_city: "Roma", religion: "RELIGION_POLYTHEISM", beliefs: [ "BELIEF_X" ] },
        { turn: 60, type: :religion_enhanced, religion: "RELIGION_POLYTHEISM", beliefs: [ "BELIEF_Y" ] },
        { turn: 90, type: :reformation_added, religion: "RELIGION_POLYTHEISM", belief: "BELIEF_Z" }
      ],
      religion
    )
  end

  test "eras and golden_ages list a civ's own events" do
    event(nil, "era_entered", 50, team: 1, civs: %w[Rome Egypt], era: "ERA_CLASSICAL")
    event("Rome", "golden_age_started", 55)

    assert_equal [ { turn: 50, era: "ERA_CLASSICAL" } ], timeline.eras("Rome")
    assert_equal [ { turn: 55, turn_end: nil } ], timeline.golden_ages("Rome")
  end

  # The DLL calls PlayerSetGoldenAge when an age begins and again when it
  # ends, and the logger names both golden_age_started. Tibet's turns in
  # india-diplo, with golden_age_turns confirming which is which.
  test "golden_ages reads every second event as the end of the age before it" do
    [ 18, 26, 57, 65 ].each { |turn| event("Tibet", "golden_age_started", turn) }

    assert_equal(
      [ { turn: 18, turn_end: 26 }, { turn: 57, turn_end: 65 } ],
      timeline.golden_ages("Tibet")
    )
  end

  test "golden_ages leaves an age still running at the end of the log without an end" do
    [ 18, 26, 57 ].each { |turn| event("Tibet", "golden_age_started", turn) }

    assert_equal({ turn: 57, turn_end: nil }, timeline.golden_ages("Tibet").last)
  end

  # Austria's turn 153 in babylon-domination.
  test "golden_ages separates an age from one begun the turn it ended" do
    [ 145, 153, 153, 159 ].each { |turn| event("Austria", "golden_age_started", turn) }

    assert_equal(
      [ { turn: 145, turn_end: 153 }, { turn: 153, turn_end: 159 } ],
      timeline.golden_ages("Austria")
    )
  end

  test "golden_ages pairs each civ's events apart from its rivals'" do
    event("Rome", "golden_age_started", 10)
    event("Greece", "golden_age_started", 12)
    event("Rome", "golden_age_started", 18)

    assert_equal [ { turn: 10, turn_end: 18 } ], timeline.golden_ages("Rome")
  end

  test "great_people reads an untargeted expend as the kind's instant use" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Greece", "great_person_expended", 41, great_person: "UNIT_WRITER")

    assert_equal(
      [ { turn: 40, great_person: "UNIT_SCIENTIST", fate: :expended, action: :bulb, city: nil, located: nil,
          civ: nil, killed_by: nil, confidence: nil } ],
      timeline.great_people("Rome")
    )
  end

  test "great_people reads a targeted expend from the matching same-turn improvement" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 5, y: 5)

    assert_equal :academy, timeline.great_people("Rome").first[:action]
  end

  test "great_people reads a khan's citadel the way it reads a general's" do
    event("Mongolia", "great_person_expended", 40, great_person: "UNIT_MONGOLIAN_KHAN")
    event("Mongolia", "improvement_built", 40, improvement: "IMPROVEMENT_CITADEL", x: 5, y: 5)

    assert_equal :citadel, timeline.great_people("Mongolia").first[:action]
  end

  test "great_people leaves an expend unplanted when the same-turn improvement doesn't match the kind" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_MUSICIAN")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 5, y: 5)

    assert_equal :instant, timeline.great_people("Rome").first[:action]
  end

  test "great_people separates three same-turn expends by kind against three same-turn improvements" do
    event("India", "great_person_expended", 122, great_person: "UNIT_ENGINEER")
    event("India", "great_person_expended", 122, great_person: "UNIT_SCIENTIST")
    event("India", "great_person_expended", 122, great_person: "UNIT_MUSICIAN")
    event("India", "improvement_built", 122, improvement: "IMPROVEMENT_MANUFACTORY", x: 1, y: 1)
    event("India", "improvement_built", 122, improvement: "IMPROVEMENT_ACADEMY", x: 2, y: 2)
    event("India", "improvement_built", 122, improvement: "IMPROVEMENT_CONCERT", x: 3, y: 3)

    actions = timeline.great_people("India").index_by { |g| g[:great_person] }.transform_values { |g| g[:action] }

    assert_equal({ "UNIT_ENGINEER" => :manufactory, "UNIT_SCIENTIST" => :academy, "UNIT_MUSICIAN" => :festival }, actions)
  end

  test "great_people lets one same-turn improvement be claimed by one of two expends of its kind" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 1, y: 1)

    assert_equal %i[academy bulb], timeline.great_people("Rome").map { |g| g[:action] }.sort
  end

  test "great_people places two same-turn expends of one kind on their own improvements" do
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    event("Rome", "city_founded", 2, city: "Antium", x: 30, y: 30)
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 10, y: 11)
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 30, y: 31)

    assert_equal %w[Antium Roma], timeline.great_people("Rome").map { |g| g[:city] }.sort
  end

  # Chile's turn 149 in chile-vs-vietnam, less the other kinds expended that turn.
  test "great_people leaves the founding to the prophet no holy site was claimed by" do
    event("Chile", "religion_founded", 149, religion: "RELIGION_X", beliefs: [ "BELIEF_X" ])
    event("Chile", "great_person_expended", 149, great_person: "UNIT_PROPHET")
    event("Chile", "improvement_built", 149, improvement: "IMPROVEMENT_HOLY_SITE", x: 13, y: 29)
    event("Chile", "great_person_expended", 149, great_person: "UNIT_PROPHET")
    event("Chile", "improvement_built", 149, improvement: "IMPROVEMENT_HOLY_SITE", x: 13, y: 31)
    event("Chile", "great_person_expended", 149, great_person: "UNIT_PROPHET")

    actions = timeline.great_people("Chile").map { |g| g[:action] }

    assert_equal %i[found_religion holy_site holy_site], actions.sort
  end

  test "great_people treats the mod's civ-unique prophet analogues as prophets" do
    event("Tibet", "great_person_expended", 64, great_person: "UNIT_DALAILAMA")
    event("Tibet", "great_person_expended", 79, great_person: "UNIT_DALAILAMA")
    event("Tibet", "improvement_built", 79, improvement: "IMPROVEMENT_HOLY_SITE", x: 5, y: 5)

    religious_actions = timeline.great_people("Tibet").map { |g| g[:action] }

    assert_equal [ :religious_action, :holy_site ], religious_actions
  end

  test "great_people reads a prophet expended the turn its civ founded a religion as the founding" do
    event("Arabia", "great_person_expended", 50, great_person: "UNIT_PROPHET")
    event("Arabia", "religion_founded", 50, religion: "RELIGION_ISLAM", beliefs: [ "BELIEF_X" ])

    assert_equal :found_religion, timeline.great_people("Arabia").first[:action]
  end

  test "great_people reads a prophet expended the turn its civ enhanced a religion as the enhancement" do
    event("Arabia", "great_person_expended", 51, great_person: "UNIT_PROPHET")
    event("Arabia", "religion_enhanced", 51, religion: "RELIGION_ISLAM", beliefs: [ "BELIEF_Y" ])

    assert_equal :enhance_religion, timeline.great_people("Arabia").first[:action]
  end

  test "great_people lets each founding and enhancement be claimed by one of the prophets expended that turn" do
    3.times { event("Chile", "great_person_expended", 149, great_person: "UNIT_PROPHET") }
    event("Chile", "religion_founded", 149, religion: "RELIGION_X", beliefs: [ "BELIEF_X" ])
    event("Chile", "religion_enhanced", 149, religion: "RELIGION_X", beliefs: [ "BELIEF_Y" ])

    actions = timeline.great_people("Chile").map { |g| g[:action] }

    assert_equal [ :found_religion, :enhance_religion, :religious_action ], actions
  end

  test "great_people leaves another civ's founding unclaimed by this one's prophet" do
    event("Rome", "great_person_expended", 50, great_person: "UNIT_PROPHET")
    event("Greece", "religion_founded", 50, religion: "RELIGION_X", beliefs: [ "BELIEF_X" ])

    assert_equal :religious_action, timeline.great_people("Rome").first[:action]
  end

  test "great_people gives a general a citadel action when planted, nil when not" do
    event("Rome", "great_person_expended", 70, great_person: "UNIT_GREAT_GENERAL")
    event("Rome", "improvement_built", 70, improvement: "IMPROVEMENT_CITADEL", x: 1, y: 1)
    event("Rome", "great_person_expended", 80, great_person: "UNIT_GREAT_GENERAL")

    actions = timeline.great_people("Rome").map { |g| g[:action] }

    assert_equal [ :citadel, nil ], actions
  end

  test "great_people reads a musician's planted festival, which the mod lets it build" do
    event("India", "great_person_expended", 122, great_person: "UNIT_MUSICIAN")
    event("India", "improvement_built", 122, improvement: "IMPROVEMENT_CONCERT", x: 1, y: 1)

    assert_equal :festival, timeline.great_people("India").first[:action]
  end

  test "great_people reads an admiral's dock under a civ's own name for it" do
    event("Chile", "great_person_expended", 149, great_person: "UNIT_GREAT_ADMIRAL")
    event("Chile", "improvement_built", 149, improvement: "IMPROVEMENT_CHILE_DOCK", x: 1, y: 1)

    assert_equal :dock, timeline.great_people("Chile").first[:action]
  end

  test "great_people tells a prophet's two improvements apart" do
    event("Lithuania", "great_person_expended", 60, great_person: "UNIT_PROPHET")
    event("Lithuania", "improvement_built", 60, improvement: "IMPROVEMENT_SACRED_GROVE", x: 1, y: 1)

    assert_equal :sacred_grove, timeline.great_people("Lithuania").first[:action]
  end

  # A landmark is the archaeologist's work, and the artist plants nothing.
  test "great_people never reads an artist as planting a landmark" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_LANDMARK", x: 1, y: 1)

    assert_equal :great_work, timeline.great_people("Rome").first[:action]
  end

  test "great_people reads an artist expended the turn a golden age began as that golden age" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")
    event("Rome", "golden_age_started", 40)

    assert_equal :golden_age, timeline.great_people("Rome").first[:action]
  end

  test "great_people reads an artist expended with no golden age that turn as a great work" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")
    event("Rome", "golden_age_started", 41)

    assert_equal :great_work, timeline.great_people("Rome").first[:action]
  end

  test "great_people reads an artist expended the turn a golden age ended as a great work" do
    event("Rome", "golden_age_started", 32)
    event("Rome", "golden_age_started", 40)
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")

    assert_equal :great_work, timeline.great_people("Rome").first[:action]
  end

  test "great_people lets one golden age be claimed by one of two artists expended that turn" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")
    event("Rome", "golden_age_started", 40)

    assert_equal [ :golden_age, :great_work ], timeline.great_people("Rome").map { |g| g[:action] }
  end

  test "great_people leaves another civ's golden age unclaimed by this one's artist" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_ARTIST")
    event("Greece", "golden_age_started", 40)

    assert_equal :great_work, timeline.great_people("Rome").first[:action]
  end

  # An expend that planted an improvement spent itself on the plot, so it
  # must not take the age away from the artist expended beside it.
  test "great_people gives a golden age to an artist over a prophet who planted that turn" do
    event("Tibet", "great_person_expended", 64, great_person: "UNIT_DALAILAMA")
    event("Tibet", "improvement_built", 64, improvement: "IMPROVEMENT_HOLY_SITE", x: 1, y: 1)
    event("Tibet", "great_person_expended", 64, great_person: "UNIT_ARTIST")
    event("Tibet", "golden_age_started", 64)

    actions = timeline.great_people("Tibet").index_by { |g| g[:great_person] }.transform_values { |g| g[:action] }

    assert_equal({ "UNIT_DALAILAMA" => :holy_site, "UNIT_ARTIST" => :golden_age }, actions)
  end

  test "great_people reads a writer's instant use as the pair the log cannot separate" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_WRITER")

    assert_equal :instant, timeline.great_people("Rome").first[:action]
  end

  test "great_people reads the mod's unique artist, musician and merchant as their kinds" do
    event("Italy", "great_person_expended", 40, great_person: "UNIT_ITALARTIST")
    event("Italy", "golden_age_started", 40)
    event("Cuba", "great_person_expended", 50, great_person: "UNIT_LEU_COMPARSA_FOLKLORICA")
    event("Venice", "great_person_expended", 60, great_person: "UNIT_VENETIAN_MERCHANT")
    event("Venice", "improvement_built", 60, improvement: "IMPROVEMENT_CUSTOMS_HOUSE", x: 1, y: 1)

    assert_equal :golden_age, timeline.great_people("Italy").first[:action]
    assert_equal :instant, timeline.great_people("Cuba").first[:action]
    assert_equal :customs_house, timeline.great_people("Venice").first[:action]
  end

  test "great_people_born counts the mod's unique great people as births" do
    event("Italy", "unit_created", 12, unit: "UNIT_ITALARTIST", city: "Roma")

    assert_equal(
      [ { turn: 12, great_person: "UNIT_ITALARTIST", city: "Roma" } ],
      timeline.great_people_born("Italy")
    )
  end

  test "a great person killed on a rival's ground names whose ground it was" do
    event("Greece", "city_founded", 1, city: "Athens", x: 10, y: 10)
    event("Rome", "unit_lost", 60, unit: "UNIT_MUSICIAN", killed_by: "Greece", x: 10, y: 11)

    assert_equal [ "Athens", "Greece", :owned ], timeline.great_people("Rome").first.values_at(:city, :civ, :located)
  end

  test "a great person killed on nobody's ground names the nearest city's civ as an inference" do
    event("Greece", "city_founded", 1, city: "Athens", x: 10, y: 10)
    event("Rome", "unit_lost", 60, unit: "UNIT_MUSICIAN", killed_by: "Greece", x: 13, y: 10)

    assert_equal [ "Athens", "Greece", :nearest ], timeline.great_people("Rome").first.values_at(:city, :civ, :located)
  end

  # A targeted expend is the one great-person act that leaves a plot behind,
  # and the plot is the only thing that can say which city got the academy.
  test "a targeted expend names the city whose land the improvement went on" do
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 10, y: 11)

    assert_equal(
      { turn: 40, great_person: "UNIT_SCIENTIST", fate: :expended, action: :academy, city: "Roma",
        located: :owned, civ: "Rome", killed_by: nil, confidence: nil },
      timeline.great_people("Rome").first
    )
  end

  test "an improvement outside everybody's borders places the expend as an inference" do
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "improvement_built", 40, improvement: "IMPROVEMENT_ACADEMY", x: 13, y: 10)

    assert_equal [ "Roma", :nearest ], timeline.great_people("Rome").first.values_at(:city, :located)
  end

  # A citadel is the one great-person improvement that can land outside its
  # builder's borders, and then the city it names is the one it was planted
  # against.
  test "a citadel on a rival's border names the rival's city" do
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    event("Greece", "city_founded", 2, city: "Athens", x: 16, y: 10)
    event("Rome", "great_person_expended", 70, great_person: "UNIT_GREAT_GENERAL")
    event("Rome", "improvement_built", 70, improvement: "IMPROVEMENT_CITADEL", x: 14, y: 10)

    assert_equal [ "Athens", :adjacent ], timeline.great_people("Rome").first.values_at(:city, :located)
  end

  test "great_people reads a great person killed by an enemy" do
    event("Rome", "unit_lost", 60, unit: "UNIT_GREAT_GENERAL", city: "Roma", killed_by: "Greece")

    assert_equal(
      [ { turn: 60, great_person: "UNIT_GREAT_GENERAL", fate: :killed, action: nil, city: "Roma", located: :logged,
          civ: nil, killed_by: "Greece", confidence: nil } ],
      timeline.great_people("Rome")
    )
  end

  test "a great person killed in the field is placed by the land it fell on" do
    event("Rome", "city_founded", 1, city: "Roma", x: 10, y: 10)
    event("Rome", "unit_lost", 60, unit: "UNIT_GREAT_GENERAL", killed_by: "Greece", x: 10, y: 11)

    assert_equal [ "Roma", :owned ], timeline.great_people("Rome").first.values_at(:city, :located)
  end

  test "great_people reads a great person lost with no killer as disbanded" do
    event("Rome", "unit_lost", 60, unit: "UNIT_ENGINEER")

    assert_equal(
      [ { turn: 60, great_person: "UNIT_ENGINEER", fate: :disbanded, action: nil, city: nil, located: nil,
          civ: nil, killed_by: nil, confidence: nil } ],
      timeline.great_people("Rome")
    )
  end

  test "great_people does not double-count the UnitPrekill echo of an expend as a separate loss" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "unit_lost", 40, unit: "UNIT_SCIENTIST")

    assert_equal 1, timeline.great_people("Rome").size
    assert_equal :expended, timeline.great_people("Rome").first[:fate]
  end

  # Austria's scientist, killed by Babylon on turn 192 while Austria spent
  # another great person that same turn. The echo rule discards it; the
  # reconciled log says outright that it was a kill.
  test "great_people keeps a great person killed on a turn its civ also spent one" do
    event("Austria", "great_person_expended", 192, great_person: "UNIT_ENGINEER")
    event("Austria", "unit_lost", 192, unit: "UNIT_ENGINEER", cause: "expended", confidence: "confirmed")
    event("Austria", "unit_lost", 192, unit: "UNIT_SCIENTIST", cause: "killed",
          killer: "Babylon", confidence: "confirmed")

    fates = timeline.great_people("Austria").map { |g| g.values_at(:great_person, :fate) }

    assert_equal [ [ "UNIT_ENGINEER", :expended ], [ "UNIT_SCIENTIST", :killed ] ], fates.sort
  end

  test "great_people reads a killer the loss itself never named" do
    event("Rome", "unit_lost", 60, unit: "UNIT_MUSICIAN", cause: "killed",
          killer: "Greece", confidence: "confirmed")

    assert_equal [ :killed, "Greece" ], timeline.great_people("Rome").sole.values_at(:fate, :killed_by)
  end

  test "great_people reads a great person nobody is recorded killing as disbanded" do
    event("Rome", "unit_lost", 60, unit: "UNIT_MUSICIAN", cause: "killed",
          killer: "Barbarians", confidence: "inferred")

    assert_equal [ :disbanded, nil ], timeline.great_people("Rome").sole.values_at(:fate, :killed_by)
  end

  test "great_people leaves a removal the reconciler called an expend out of the losses" do
    event("Rome", "great_person_expended", 40, great_person: "UNIT_SCIENTIST")
    event("Rome", "unit_lost", 40, unit: "UNIT_SCIENTIST", cause: "expended", confidence: "confirmed")

    assert_equal [ :expended ], timeline.great_people("Rome").map { |g| g[:fate] }
  end

  # The mod's unique great people sit outside the reconciler's list, so
  # their expends arrive mislabelled as barbarian kills. UnitLosses reads
  # them as unclassified, which drops this civ back on the echo rule.
  test "great_people falls back to the echo rule for a great person the reconciler mislabels" do
    event("Tibet", "great_person_expended", 80, great_person: "UNIT_DALAILAMA")
    event("Tibet", "unit_lost", 80, unit: "UNIT_DALAILAMA", cause: "killed",
          killer: "Barbarians", confidence: "inferred")

    assert_equal [ :expended ], timeline.great_people("Tibet").map { |g| g[:fate] }
  end

  test "great_people ignores a lost unit that isn't a great person" do
    event("Rome", "unit_lost", 10, unit: "UNIT_WARRIOR", killed_by: "Greece")

    assert_empty timeline.great_people("Rome")
  end

  test "great_people_born lists a civ's own great-person births, ignoring ordinary units and other civs" do
    event("Rome", "unit_created", 12, unit: "UNIT_SCIENTIST", city: "Roma")
    event("Rome", "unit_created", 13, unit: "UNIT_WARRIOR", city: "Roma")
    event("Greece", "unit_created", 14, unit: "UNIT_WRITER", city: "Athens")

    assert_equal(
      [ { turn: 12, great_person: "UNIT_SCIENTIST", city: "Roma" } ],
      timeline.great_people_born("Rome")
    )
  end

  test "great_people_born tolerates a birth with no recorded city" do
    event("Rome", "unit_created", 12, unit: "UNIT_ENGINEER")

    assert_equal(
      [ { turn: 12, great_person: "UNIT_ENGINEER", city: nil } ],
      timeline.great_people_born("Rome")
    )
  end

  test "wonders lists world and national wonders built by a civ, ignoring regular buildings" do
    event("Rome", "building_constructed", 33, building: "BUILDING_PYRAMID", city: "Roma", wonder: "world")
    event("Rome", "building_constructed", 70, building: "BUILDING_WRITERS_GUILD", city: "Roma", wonder: "national")
    event("Rome", "building_constructed", 12, building: "BUILDING_GRANARY", city: "Roma")
    event("Greece", "building_constructed", 40, building: "BUILDING_GREAT_LIBRARY", city: "Athens", wonder: "world")

    assert_equal(
      [
        { turn: 33, building: "BUILDING_PYRAMID", city: "Roma", class: :world },
        { turn: 70, building: "BUILDING_WRITERS_GUILD", city: "Roma", class: :national }
      ],
      timeline.wonders("Rome")
    )
  end

  test "buildings lists every building a civ finished, in turn order, wonders included" do
    event("Rome", "building_constructed", 33, building: "BUILDING_PYRAMID", city: "Roma", wonder: "world")
    event("Rome", "building_constructed", 12, building: "BUILDING_GRANARY", city: "Roma")
    event("Rome", "building_constructed", 25, building: "BUILDING_WORKSHOP", city: "Ostia")
    event("Greece", "building_constructed", 20, building: "BUILDING_UNIVERSITY", city: "Athens")

    assert_equal(
      [
        { turn: 12, building: "BUILDING_GRANARY", city: "Roma", class: nil },
        { turn: 25, building: "BUILDING_WORKSHOP", city: "Ostia", class: nil },
        { turn: 33, building: "BUILDING_PYRAMID", city: "Roma", class: :world }
      ],
      timeline.buildings("Rome")
    )
  end

  test "city_states tracks friendship, alliance and ally changes involving a civ" do
    event("Rome", "city_state_friendship_changed", 12, city_state: "Cahokia", friends: true, old_friendship: 20, new_friendship: 35)
    event("Rome", "city_state_alliance_changed", 20, city_state: "Cahokia", allied: true, old_friendship: 60, new_friendship: 94)
    event(nil, "city_state_ally_changed", 20, city_state: "Cahokia", old_ally: nil, new_ally: "Rome")
    event(nil, "city_state_ally_changed", 40, city_state: "Cahokia", old_ally: "Rome", new_ally: "Greece")

    city_states = timeline.city_states("Rome")

    assert_equal(
      [
        { turn: 12, type: :friendship_changed, city_state: "Cahokia", friends: true, old_friendship: 20, new_friendship: 35 },
        { turn: 20, type: :alliance_changed, city_state: "Cahokia", allied: true, old_friendship: 60, new_friendship: 94 },
        { turn: 20, type: :ally_gained, city_state: "Cahokia" },
        { turn: 40, type: :ally_lost, city_state: "Cahokia" }
      ],
      city_states
    )
  end

  test "wars lists periods with role, opponents and an ongoing war when no peace followed" do
    event(nil, "war_declared", 30, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])
    event(nil, "peace_made", 45, team_a: 1, team_a_civs: %w[Rome], team_b: 2, team_b_civs: %w[Greece])
    event(nil, "war_declared", 100, attacker_team: 3, attacker_civs: %w[Carthage], defender_team: 1, defender_civs: %w[Rome])

    wars = timeline.wars("Rome")

    assert_equal 2, wars.size

    first_war = wars.first
    assert_equal 30, first_war[:turn_declared]
    assert_equal 45, first_war[:turn_peace]
    assert_equal :attacker, first_war[:role]
    assert_equal %w[Greece], first_war[:opponents]

    second_war = wars.second
    assert_equal 100, second_war[:turn_declared]
    assert_nil second_war[:turn_peace]
    assert_equal :defender, second_war[:role]
    assert_equal %w[Carthage], second_war[:opponents]
  end

  test "wars computes the balance of units and cities against the opponent within the war window" do
    event(nil, "war_declared", 10, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])
    event(nil, "peace_made", 30, team_a: 1, team_a_civs: %w[Rome], team_b: 2, team_b_civs: %w[Greece])

    # Rome kills a Greek unit and captures a Greek city during the war.
    event(nil, "unit_killed", 12, killer: "Rome", victim: "Greece", unit: "UNIT_WARRIOR")
    event(nil, "city_captured", 15, city: "Athens", old_owner: "Greece", new_owner: "Rome")
    # Rome loses a unit to Greece too.
    event(nil, "unit_killed", 20, killer: "Greece", victim: "Rome", unit: "UNIT_ARCHER")
    # Unrelated combat against a third civ outside this war must not count.
    event(nil, "unit_killed", 22, killer: "Rome", victim: "Carthage", unit: "UNIT_SPEARMAN")
    # Outside the war window (after peace) must not count.
    event(nil, "unit_killed", 35, killer: "Rome", victim: "Greece", unit: "UNIT_CATAPULT")

    war = timeline.wars("Rome").first

    assert_equal 1, war[:units_killed]
    assert_equal 1, war[:units_lost]
    assert_equal 1, war[:cities_captured]
    assert_equal 0, war[:cities_lost]
  end

  test "wars carries the diplomatic ties still standing with the opponent when war was declared" do
    event("Rome", "embassy_established", 86, other_civ: "Greece")
    event("Greece", "embassy_established", 86, other_civ: "Rome")
    event(nil, "war_declared", 144, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])
    event("Rome", "embassy_ended", 145, other_civ: "Greece")
    event("Greece", "embassy_ended", 145, other_civ: "Rome")

    war = timeline.wars("Rome").first

    assert_equal(
      [ { type: "embassy", from_turn: 86, to_turn: 144, with: "Greece" } ],
      war[:ties_at_declaration]
    )
  end

  test "wars carries no ties at declaration when none were standing" do
    event(nil, "war_declared", 30, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])

    assert_equal [], timeline.wars("Rome").first[:ties_at_declaration]
  end

  test "wars excludes a tie that had already ended before the war was declared" do
    event("Rome", "embassy_established", 10, other_civ: "Greece")
    event("Greece", "embassy_established", 10, other_civ: "Rome")
    event("Rome", "embassy_ended", 20, other_civ: "Greece")
    event("Greece", "embassy_ended", 20, other_civ: "Rome")
    event(nil, "war_declared", 30, attacker_team: 1, attacker_civs: %w[Rome], defender_team: 2, defender_civs: %w[Greece])

    assert_equal [], timeline.wars("Rome").first[:ties_at_declaration]
  end

  test "irrelevance returns the vote that removed the civ from contention" do
    event(nil, "mp_proposal_result", 120, type: "irrelevance", status: "passed",
      owner: "India", subject: "Rome", yes_votes: 4, no_votes: 1)

    assert_equal(
      { turn: 120, proposer: "India", yes_votes: 4, no_votes: 1 },
      timeline.irrelevance("Rome")
    )
  end

  test "irrelevance is nil for a civ that was never voted irrelevant" do
    event(nil, "mp_proposal_result", 120, type: "irrelevance", status: "passed",
      owner: "India", subject: "Rome", yes_votes: 4, no_votes: 1)

    assert_nil timeline.irrelevance("India")
  end

  private

  def timeline
    @timeline ||= PlayerTimeline.new(@game)
  end

  def city_snapshot(civ, turn, city, population:, buildings: 0, yield_science: 0, resistance_turns: 0,
                    occupied: false, puppet: false, razing: false)
    event(civ, "city_snapshot", turn, city: city, population: population, buildings: buildings,
          yield_science: yield_science, yield_production: 0, yield_gold: 0, yield_culture: 0,
          yield_faith: 0, resistance_turns: resistance_turns, occupied: occupied, puppet: puppet,
          razing: razing)
  end

  def snapshot_with_influence(civ, turn, opponent, points:, trend:, level: "INFLUENCE_LEVEL_UNKNOWN")
    event(civ, "snapshot", turn,
          influence: [ { "civ" => opponent, "points" => points, "level" => level, "trend" => trend } ])
  end

  def event(civ, event_type, turn, extra = {})
    @seq += 1
    payload = extra.stringify_keys.merge("event" => event_type, "turn" => turn)
    payload["civ"] = civ if civ
    @game.game_events.create!(
      seq: @seq,
      session_index: 0,
      turn: turn,
      event_type: event_type,
      civ: civ,
      payload: payload
    )
  end
end
