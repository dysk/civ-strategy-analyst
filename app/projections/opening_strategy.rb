# Which policy branch a civ opened into, and how long it took to close it.
# docs/ideal-opening.md's classification join: PlayerTimeline#policies'
# first :branch_adopted entry is the opening, before any tall/wide or
# Tradition/Liberty/Honor/Piety label gets attached to it.
class OpeningStrategy
  extend Projection

  def initialize(game)
    @game = game
    @timeline = PlayerTimeline.for(game)
  end

  def branch(civ)
    opened(civ)&.fetch(:name)
  end

  # docs/ideal-opening.md "General, any opening": first researched tech
  # should be Mining. A hut tech ahead of any deliberate research is a
  # windfall, not a choice, so it's skipped - unless it's Mining itself,
  # which satisfies the goal (revealing Iron early) regardless of how it
  # arrived.
  def first_tech(civ)
    @timeline.techs(civ).find { |entry| entry[:source] == :research || entry[:tech] == "TECH_MINING" }&.fetch(:tech)
  end

  # The game log never fires a distinct "finisher policy adopted" event, so
  # a branch closes once all five of LekmodBranchPolicies::BRANCHES' member
  # policies for it have been adopted - the same signal
  # KeyMomentDetector#policy_branch_completions uses.
  def closed_opening(civ)
    opening = opened(civ)
    return unless opening

    finished_turn = branch_finished_turn(civ, opening[:name])

    { branch: opening[:name], opened_turn: opening[:turn],
      finished_turn: finished_turn, turns_to_close: finished_turn && finished_turn - opening[:turn] }
  end

  # docs/ideal-opening.md "Worker theft — two independent paths", Path A: a
  # war the civ declared on a city-state, opened by taking its worker alive
  # rather than trading blows with it - a raid, not a real war. WarCasualties
  # already tells the two apart via first_blood; it takes the {turn,
  # turn_peace, attacker_civs, defender_civs} shape PlayerTimeline#wars
  # doesn't hand out directly, so it's rebuilt here from the one-sided
  # {civ, opponents} a war period carries for its own side.
  def worker_raids(civ)
    @timeline.wars(civ).select { |war| war[:role] == :attacker }.filter_map do |war|
      city_state = war[:opponents].first
      next unless @game.city_state_civs.include?(city_state)

      casualties_war = { turn: war[:turn_declared], turn_peace: war[:turn_peace],
                          attacker_civs: [ civ ], defender_civs: war[:opponents] }
      first_blood = war_casualties.first_blood(casualties_war)
      next unless first_blood && first_blood[:unit] == "UNIT_WORKER" && first_blood[:fate] == :captured

      { city_state: city_state, declared_turn: war[:turn_declared],
        captured_turn: first_blood[:turn], peace_turn: war[:turn_peace] }
    end
  end

  # docs/ideal-opening.md "Worker theft — two independent paths", Path B:
  # no war needed, just a city-state bullied for a unit. The mod's bully
  # penalties are fixed constants (-15 influence for gold, -50 for a
  # unit), so a friendship delta near -50 is checked against that exact
  # number rather than calibrated from the game's own data. Corroborated
  # against a worker actually appearing for the civ around that turn,
  # since a friendship swing near -50 could in principle come from
  # something else entirely.
  BULLY_WORKER_PENALTY = -50
  TOLERANCE = 3
  CORROBORATION_WINDOW = 1

  def bullied_workers(civ)
    @timeline.city_states(civ).select { |entry| entry[:type] == :friendship_changed }.filter_map do |entry|
      delta = entry[:new_friendship] - entry[:old_friendship]
      next unless (delta - BULLY_WORKER_PENALTY).abs <= TOLERANCE
      next unless worker_appeared?(civ, entry[:turn])

      { turn: entry[:turn], city_state: entry[:city_state], delta: delta }
    end
  end

  # docs/ideal-opening.md "National College timing": turn 100 on standard
  # speed, scaled by GameSpeed and WorldSize from game start. A Liberty
  # opening also reports turns after the finisher, since the checklist
  # expects its college only once the tree closes.
  NATIONAL_COLLEGE_TARGET_STANDARD_TURNS = 100
  NATIONAL_COLLEGE_BUILDINGS = %w[BUILDING_NATIONAL_COLLEGE BUILDING_ISRAEL_NATIONAL_COLLEGE].freeze

  def national_college(civ)
    built_turn = @timeline.buildings(civ).find { |b| NATIONAL_COLLEGE_BUILDINGS.include?(b[:building]) }&.fetch(:turn)
    target = national_college_target_turn

    { built_turn: built_turn, target_turn: target, turns_early: built_turn && target - built_turn,
      turns_after_finisher: turns_after_liberty_finisher(civ, built_turn) }
  end

  # docs/ideal-opening.md "General, any opening": open with 2 scouts. Grades
  # the civ's first OPENING_ITEMS_WINDOW production outputs (units trained
  # and buildings constructed, merged by turn) by how many of them, and
  # which ones, were scouts - a civ-unique replacement (WarCasualties'
  # SCOUT_UNITS, reused rather than duplicated) counts the same as
  # UNIT_SCOUT. interrupted_by names whatever sits between the first two
  # scouts when the opening isn't a clean back-to-back pair, so a report
  # can say what displaced the second scout instead of just that it did.
  OPENING_ITEMS_WINDOW = 4

  def opening_scouts(civ)
    items = first_built_items(civ)
    scout_indices = items.each_index.select { |i| scout?(items[i]) }

    { category: scout_category(scout_indices), scout_count: scout_indices.size,
      interrupted_by: interrupted_by(items, scout_indices), items: items }
  end

  # docs/ideal-opening.md "Wide: close city spacing" - EmpireGeometry
  # already computes mean_spacing on every founding or capture; this
  # samples it as of the same early-game boundary EarlyGame uses to mark
  # the end of the opening, so a city founded after the opening already
  # closed doesn't count toward how the opening was played.
  def city_spacing(civ)
    boundary_turn = EarlyGame.for(@game).for_civ(civ)[:end_turn]
    entry = geometry.series(civ).select { |e| e[:turn] <= boundary_turn }.last

    return { turn: nil, cities: nil, mean_spacing: nil } unless entry

    entry.slice(:turn, :cities, :mean_spacing)
  end

  # docs/ideal-opening.md "Workers per city" - only ever recoverable as an
  # empire-wide ratio (the log has no per-city worker assignment), sampled
  # at the same early-game boundary city_spacing uses. Counted off
  # OrderOfBattle rather than unit_trained: a produced worker fires both
  # unit_trained and unit_created on the same turn, so summing them would
  # double count it, where OrderOfBattle's unit_created/unit_lost ledger
  # already nets losses out for free.
  def workers_per_city(civ)
    boundary_turn = EarlyGame.for(@game).for_civ(civ)[:end_turn]
    cities = city_spacing(civ)[:cities]
    workers = order_of_battle.at(boundary_turn, civ)["UNIT_WORKER"] || 0

    { turn: boundary_turn, workers: workers, cities: cities, ratio: cities && workers.to_f / cities }
  end

  # docs/ideal-opening.md's tall/wide split. City count at the early-game
  # boundary is the primary signal, since it's what the checklist's own
  # bands (tall 4-6, wide 6-10) actually measure. The shared boundary at 6
  # cities falls back to the opening branch, but only for the two branches
  # with a settled style in this mod - Tradition tall, Liberty wide. Honor
  # and Piety are played both ways, so a tie there stays unresolved rather
  # than guessed. mean_spacing rides along for context; it never decides
  # the verdict, since the checklist treats it as an effect of wide play,
  # not a cause of it.
  STYLE_BY_TIEBREAK_BRANCH = { "POLICY_BRANCH_TRADITION" => :tall, "POLICY_BRANCH_LIBERTY" => :wide }.freeze

  def playstyle(civ)
    spacing = city_spacing(civ)
    count = spacing[:cities]

    { style: style_for(civ, count), city_count: count, mean_spacing: spacing[:mean_spacing], branch: branch(civ) }
  end

  # docs/ideal-opening.md "Good wonder targets": the checklist's wonder
  # list is really two lists, tall and wide, plus a handful that don't
  # care about style at all - Great Lighthouse and Colossus are already
  # gated by the game to a coastal city, so a completed one is proof of
  # coastal placement on its own. Which style list applies comes from
  # playstyle, not branch directly, so a Liberty civ that only settled 5
  # cities is still graded against the tall list. An unresolved style
  # (Honor/Piety tied at 6) grades against the universal bucket only -
  # neither style list is known to apply.
  GOOD_WONDERS = {
    universal: %w[BUILDING_TEMPLE_ARTEMIS BUILDING_ORACLE BUILDING_GREAT_LIGHTHOUSE BUILDING_COLOSSUS],
    tall: %w[BUILDING_GREAT_LIBRARY BUILDING_PETRA BUILDING_CHICHEN_ITZA BUILDING_LEANING_TOWER BUILDING_HANGING_GARDEN],
    wide: %w[BUILDING_PYRAMID BUILDING_STONEHENGE]
  }.freeze

  def good_wonders(civ)
    targets = GOOD_WONDERS[:universal] + GOOD_WONDERS.fetch(playstyle(civ)[:style], [])
    built = @timeline.wonders(civ).map { |wonder| wonder[:building] } & targets

    { targets: targets, built: built }
  end

  # docs/ideal-opening.md "General, any opening": never go unhappy, or at
  # minimum minimize the number of unhappy turns. Counted against the same
  # early-game boundary city_spacing uses, so a dip after the opening
  # already closed doesn't count toward how the opening was played.
  def unhappy_turns(civ)
    boundary_turn = EarlyGame.for(@game).for_civ(civ)[:end_turn]
    turns = MetricSeries.for(@game).values("happiness", civ)
      .select { |turn, value| turn <= boundary_turn && !value.nil? && value.negative? }
      .map(&:first)

    { count: turns.size, turns: turns }
  end

  # docs/ideal-opening.md "General, any opening": no Library in a city
  # under population 6, unless rushing National College. Civ-unique Library
  # replacements (Akkad, Assyria) count the same as the base building.
  LIBRARY_BUILDINGS = %w[BUILDING_LIBRARY BUILDING_AKKAD_LIBRARY BUILDING_ROYAL_LIBRARY].freeze
  LIBRARY_MIN_POPULATION = 6

  def early_libraries(civ)
    buildings_of(civ, LIBRARY_BUILDINGS).filter_map do |b|
      population = population_at(civ, b[:city], b[:turn])
      next unless population && population < LIBRARY_MIN_POPULATION

      { turn: b[:turn], city: b[:city], population: population }
    end
  end

  # docs/ideal-opening.md "General, any opening": aim for population 10 or
  # more in the city finishing University. Reuses EarlyGame::REPLACED_BY's
  # own University list rather than duplicating it.
  UNIVERSITY_TARGET_POPULATION = 10

  def universities(civ)
    building_ids = [ "BUILDING_UNIVERSITY", *EarlyGame::REPLACED_BY.fetch("BUILDING_UNIVERSITY") ]

    buildings_of(civ, building_ids).map do |b|
      population = population_at(civ, b[:city], b[:turn])
      { turn: b[:turn], city: b[:city], population: population,
        on_target: population && population >= UNIVERSITY_TARGET_POPULATION }
    end
  end

  # docs/ideal-opening.md "Tall: caravans feeding the capital as early as
  # possible". The capital is the civ's first founded city, per the
  # checklist's own notion of one - not CapitalProximity's, which is
  # gated on having map coordinates logged and would silently drop a
  # civ that lacks them for a question that has nothing to do with
  # geometry.
  def caravans_to_capital(civ)
    capital = capital_city(civ)
    routes = capital ? food_routes_to(civ, capital) : []

    { capital: capital, routes: routes, first_turn: routes.first&.fetch(:turn) }
  end

  # Gap fillers: policies a civ had to take after closing its opening
  # while the branch it aimed at next was still locked behind an era.
  # The target is the second branch it closed, or else the one it put
  # the most policies into. Opening a branch costs a policy too, so an
  # opener counts as a filler. Timing is graded only when fillers exist:
  # near_miss when the last filler came just before the required era, and
  # delay counts the turns the civ went without the target after unlocking it.
  BRANCH_ERA_PREREQS = {
    "POLICY_BRANCH_AESTHETICS" => "ERA_CLASSICAL",
    "POLICY_BRANCH_EXPLORATION" => "ERA_MEDIEVAL",
    "POLICY_BRANCH_COMMERCE" => "ERA_MEDIEVAL",
    "POLICY_BRANCH_PATRONAGE" => "ERA_MEDIEVAL",
    "POLICY_BRANCH_RATIONALISM" => "ERA_RENAISSANCE"
  }.freeze
  ERAS = %w[ERA_ANCIENT ERA_CLASSICAL ERA_MEDIEVAL ERA_RENAISSANCE ERA_INDUSTRIAL ERA_MODERN ERA_POSTMODERN ERA_FUTURE].freeze
  GAP_FILLER_MARGIN_STANDARD_TURNS = 5

  def gap_fillers(civ)
    finished_turn = closed_opening(civ)&.fetch(:finished_turn)
    target = finished_turn && second_branch(civ)
    return unless target

    required_era = BRANCH_ERA_PREREQS[target]
    era_turn = required_era && era_turn(civ, required_era)
    target_turn = branch_entries(civ).find { |e| e[:branch] == target }[:turn]
    fillers = fillers(civ, target, required_era, finished_turn, [ era_turn, target_turn ].compact.min)

    { target: target, required_era: required_era, fillers: fillers,
      **filler_timing(fillers, era_turn, target_turn), filler_wonders: filler_wonders(civ, fillers) }
  end

  # The wonder each branch opener unlocks, per the mod's PolicyBranchType.
  BRANCH_WONDERS = {
    "POLICY_BRANCH_TRADITION" => "BUILDING_HANGING_GARDEN",
    "POLICY_BRANCH_LIBERTY" => "BUILDING_PYRAMID",
    "POLICY_BRANCH_HONOR" => "BUILDING_STATUE_ZEUS",
    "POLICY_BRANCH_PIETY" => "BUILDING_MOSQUE_OF_DJENNE",
    "POLICY_BRANCH_PATRONAGE" => "BUILDING_FORBIDDEN_PALACE",
    "POLICY_BRANCH_AESTHETICS" => "BUILDING_UFFIZI",
    "POLICY_BRANCH_COMMERCE" => "BUILDING_BIG_BEN",
    "POLICY_BRANCH_EXPLORATION" => "BUILDING_TOWER_OF_BELEM",
    "POLICY_BRANCH_RATIONALISM" => "BUILDING_PORCELAIN_TOWER"
  }.freeze

  private

  def second_branch(civ)
    branches = branch_entries(civ).map { |e| e[:branch] }.uniq - [ branch(civ) ]
    closed = branches.filter_map { |b| (turn = branch_finished_turn(civ, b)) && [ turn, b ] }.min&.last

    closed || branches.max_by { |b| branch_entries(civ).count { |e| e[:branch] == b } }
  end

  # nil when the log carries no era for the civ, so locked and unlocked
  # can't be told apart.
  def fillers(civ, target, required_era, finished_turn, cutoff_turn)
    return [] unless required_era
    return unless era_known?(civ)

    branch_entries(civ)
      .select { |e| e[:branch] != target && e[:turn] > finished_turn && e[:turn] < cutoff_turn }
      .map { |e| e.slice(:turn, :name) }
  end

  def filler_wonders(civ, fillers)
    Array(fillers).filter_map { |filler| BRANCH_WONDERS[filler[:name]] && filler_wonder(civ, filler[:name]) }
  end

  def filler_wonder(civ, branch)
    building = BRANCH_WONDERS.fetch(branch)
    completion = @game.event_log.of_type("building_constructed").find { |e| e.payload["building"] == building }
    first_producing = @game.event_log.of_type("city_snapshot")
      .select { |e| e.civ == civ && e.payload["producing"] == building }.min_by(&:turn)

    { branch: branch, building: building, completed_by: completion&.civ,
      built_turn: completion&.civ == civ ? completion.turn : nil, producing_from_turn: first_producing&.turn }
  end

  def filler_timing(fillers, era_turn, target_turn)
    return { turns_short: nil, near_miss: nil, delay: nil } if fillers.blank? || era_turn.nil?

    margin = GameSpeed.for(@game).turns(GAP_FILLER_MARGIN_STANDARD_TURNS)
    turns_short = era_turn - fillers.last[:turn]

    { turns_short: turns_short, near_miss: turns_short <= margin, delay: target_turn - era_turn }
  end

  # Branch openers and policies of the regular (non-ideology) branches,
  # each tagged with the branch it belongs to.
  def branch_entries(civ)
    @branch_entries ||= {}
    @branch_entries[civ] ||= @timeline.policies(civ).filter_map do |e|
      branch = entry_branch(e)
      { turn: e[:turn], name: e[:name], branch: branch } if LekmodBranchPolicies::BRANCHES.key?(branch)
    end
  end

  def entry_branch(entry)
    case entry[:type]
    when :branch_adopted then entry[:name]
    when :policy_adopted then LekmodBranchPolicies::BRANCHES.find { |_, policies| policies.include?(entry[:name]) }&.first
    end
  end

  def branch_finished_turn(civ, branch)
    policies = LekmodBranchPolicies::BRANCHES.fetch(branch, [])
    adopted = @timeline.policies(civ).select { |e| e[:type] == :policy_adopted && policies.include?(e[:name]) }

    adopted.map { |e| e[:turn] }.max if policies.any? && (policies - adopted.map { |e| e[:name] }).empty?
  end

  def era_known?(civ)
    @timeline.eras(civ).any?
  end

  # An era skipped over still counts as reached.
  def era_turn(civ, era)
    @timeline.eras(civ).find { |e| ERAS.index(e[:era]).to_i >= ERAS.index(era) }&.fetch(:turn)
  end

  def turns_after_liberty_finisher(civ, built_turn)
    return unless branch(civ) == "POLICY_BRANCH_LIBERTY"

    finisher_turn = closed_opening(civ)[:finished_turn]
    built_turn && finisher_turn && built_turn - finisher_turn
  end

  def capital_city(civ)
    @game.event_log.of_type("city_founded").find { |e| e.civ == civ }&.payload&.fetch("city", nil)
  end

  def food_routes_to(civ, capital)
    @game.event_log.of_type("trade_route_established")
      .select { |e| e.civ == civ && e.payload["type"] == "food" && e.payload["to_civ"] == civ && e.payload["to_city"] == capital }
      .map { |e| { turn: e.turn, from_city: e.payload["from_city"] } }
      .sort_by { |r| r[:turn] }
  end

  def geometry = @geometry ||= EmpireGeometry.for(@game)

  def city_census = @city_census ||= CityCensus.for(@game)

  def order_of_battle = @order_of_battle ||= OrderOfBattle.for(@game)

  def buildings_of(civ, building_ids)
    @timeline.buildings(civ).select { |b| building_ids.include?(b[:building]) }
  end

  def population_at(civ, city, turn)
    city_census.snapshot(civ, turn).find { |c| c[:city] == city }&.fetch(:population)
  end

  def style_for(civ, count)
    return unless count
    return :tall if count < 6
    return :wide if count > 6

    STYLE_BY_TIEBREAK_BRANCH[branch(civ)]
  end

  def national_college_target_turn
    WorldSize.for(@game).research_turns(GameSpeed.for(@game).turns(NATIONAL_COLLEGE_TARGET_STANDARD_TURNS))
  end

  def worker_appeared?(civ, turn)
    @game.event_log.of_type("unit_created").any? do |event|
      event.civ == civ && event.payload["unit"] == "UNIT_WORKER" && (event.turn - turn).abs <= CORROBORATION_WINDOW
    end
  end

  def war_casualties = @war_casualties ||= WarCasualties.for(@game)

  def opened(civ)
    @timeline.policies(civ).find { |entry| entry[:type] == :branch_adopted }
  end

  def first_built_items(civ)
    units = @game.event_log.of_type("unit_trained").select { |e| e.civ == civ }
      .map { |e| { turn: e.turn, kind: :unit, id: e.payload["unit"] } }
    buildings = @timeline.buildings(civ).map { |b| { turn: b[:turn], kind: :building, id: b[:building] } }

    (units + buildings).sort_by { |item| item[:turn] }.first(OPENING_ITEMS_WINDOW)
  end

  def scout?(item)
    item[:kind] == :unit && WarCasualties::SCOUT_UNITS.include?(item[:id])
  end

  def scout_category(scout_indices)
    if scout_indices[0..1] == [ 0, 1 ]
      :opened_with_two_scouts
    elsif scout_indices.size >= 2
      :two_scouts_interrupted
    elsif scout_indices.size == 1
      :one_scout
    else
      :no_scouts
    end
  end

  def interrupted_by(items, scout_indices)
    return nil if scout_indices[0..1] == [ 0, 1 ] || scout_indices.size < 2

    items[(scout_indices[0] + 1)...scout_indices[1]]
  end
end
