class KeyMomentDetector
  LEADER_CHANGE_METRICS = %w[score science production].freeze
  INFLUENCE_TARGET_LEVELS = %w[INFLUENCE_LEVEL_INFLUENTIAL INFLUENCE_LEVEL_DOMINANT].freeze
  EARLY_GAME_GRACE_PERIOD_STANDARD_TURNS = 100
  MILITARY_MIGHT_SWING_THRESHOLD = 0.15

  # See docs/decisive-battles.md.
  DECISIVE_BATTLE_SHARE = 0.25
  HAPPINESS_SWING_THRESHOLD = 10
  SNOWBALL_WINDOW = 10
  SNOWBALL_MIN_STRETCH = 15
  WONDER_RACE_MIN_INVESTED = 1
  IDEOLOGY_BRANCHES = %w[POLICY_BRANCH_FREEDOM POLICY_BRANCH_ORDER POLICY_BRANCH_AUTOCRACY].freeze
  BRANCH_POLICIES = LekmodBranchPolicies::BRANCHES

  def initialize(game)
    @game = game
    @log = game.event_log
    @casualties = WarCasualties.new(game)
    @order_of_battle = OrderOfBattle.new(game)
  end

  def leader_changes
    metric_series = MetricSeries.for(@game)

    LEADER_CHANGE_METRICS.flat_map do |metric|
      metric_series.leader_changes(metric).map do |change|
        { type: :leader_change, metric: metric, turn: change[:turn], from: change[:from], to: change[:to] }
      end
    end.select { |moment| moment[:turn] > early_game_grace_period }.sort_by { |moment| moment[:turn] }
  end

  def era_leads
    of_type("era_entered")
      .group_by { |e| e.payload["era"] }
      .map do |era, events|
        first_turn = events.map(&:turn).min
        civs = events.select { |e| e.turn == first_turn }.flat_map { |e| Array(e.payload["civs"]) }
        { type: :era_lead, turn: first_turn, era: era, civs: civs }
      end
      .sort_by { |moment| moment[:turn] }
  end

  # The earliest civ to produce each kind of great person - a race the
  # game itself never scores, unlike an era, but one PlayerTimeline's
  # catalogue makes just as cheap to read off unit_created directly.
  def great_people_first_of_kind
    of_type("unit_created")
      .select { |e| PlayerTimeline::GREAT_PERSON_UNITS.key?(e.payload["unit"]) }
      .group_by { |e| PlayerTimeline::GREAT_PERSON_UNITS[e.payload["unit"]] }
      .map do |kind, events|
        first_turn = events.map(&:turn).min
        civs = events.select { |e| e.turn == first_turn }.map(&:civ).uniq
        { type: :great_person_first_of_kind, turn: first_turn, kind: kind, civs: civs }
      end
      .sort_by { |moment| moment[:turn] }
  end

  # PlayerTimeline already tells expended, killed and disbanded apart -
  # only the killed fate is a moment; a great person spent on its intended
  # use is not a loss, and a disbandment names no one to weigh it against.
  def great_people_lost
    timeline = PlayerTimeline.for(@game)
    lost_by = of_type("unit_lost")
      .select { |e| PlayerTimeline::GREAT_PERSON_UNITS.key?(e.payload["unit"]) }
      .map(&:civ).uniq

    lost_by.flat_map do |civ|
      timeline.great_people(civ).select { |g| g[:fate] == :killed }.map do |g|
        { type: :great_person_lost, turn: g[:turn], civ: civ, great_person: g[:great_person],
          kind: PlayerTimeline::GREAT_PERSON_UNITS[g[:great_person]], killed_by: g[:killed_by],
          city: g[:city], located: g[:located], confidence: g[:confidence] }
      end
    end.sort_by { |moment| moment[:turn] }
  end

  # A citadel marks where a player expects the front to be, so it is read
  # off the improvement itself. Its place names the ground it stands on,
  # which can be a rival's.
  def citadels_built
    of_type("improvement_built")
      .select { |e| e.payload["improvement"] == "IMPROVEMENT_CITADEL" }
      .map { |e| citadel_built(e) }
      .sort_by { |moment| moment[:turn] }
  end

  def religion_foundings
    of_type("religion_founded")
      .sort_by(&:turn)
      .each_with_index.map do |e, index|
        { type: :religion_founded, turn: e.turn, civ: e.civ, religion: e.payload["religion"],
          holy_city: e.payload["holy_city"], beliefs: e.payload["beliefs"], order: index + 1 }
      end
  end

  def pantheon_foundings
    of_type("pantheon_founded")
      .sort_by(&:turn)
      .map { |e| { type: :pantheon_founded, turn: e.turn, civ: e.civ, city: e.payload["city"], belief: e.payload["belief"] } }
  end

  def religion_enhancements
    of_type("religion_enhanced")
      .sort_by(&:turn)
      .map { |e| { type: :religion_enhanced, turn: e.turn, civ: e.civ, religion: e.payload["religion"], beliefs: e.payload["beliefs"] } }
  end

  def reformations
    of_type("reformation_added")
      .sort_by(&:turn)
      .map { |e| { type: :reformation_added, turn: e.turn, civ: e.civ, religion: e.payload["religion"], belief: e.payload["belief"] } }
  end

  def ideology_unlocks
    of_type("policy_branch_unlocked")
      .select { |e| IDEOLOGY_BRANCHES.include?(e.payload["branch"]) }
      .sort_by(&:turn)
      .map { |e| { type: :ideology_unlocked, turn: e.turn, civ: e.civ, ideology: e.payload["branch"] } }
  end

  # Choosing an ideology logs only its branch unlocking, so a tenet belongs to
  # the latest ideology its civ unlocked on or before the tenet's turn.
  def tenet_adoptions
    unlocks_by_civ = ideology_unlocks.group_by { |moment| moment[:civ] }

    of_type("policy_adopted").sort_by(&:turn).filter_map do |e|
      ideology = unlocks_by_civ.fetch(e.civ, []).select { |unlock| unlock[:turn] <= e.turn }.last
      next unless ideology

      { type: :tenet_adopted, turn: e.turn, civ: e.civ, ideology: ideology[:ideology], tenet: e.payload["policy"] }
    end
  end

  def policy_branch_adoptions
    of_type("policy_branch_adopted")
      .reject { |e| IDEOLOGY_BRANCHES.include?(e.payload["branch"]) }
      .sort_by(&:turn)
      .map { |e| { type: :policy_branch_adopted, turn: e.turn, civ: e.civ, branch: e.payload["branch"] } }
  end

  def policy_branch_completions
    of_type("policy_adopted")
      .group_by(&:civ)
      .flat_map do |civ, events|
        adopted_policies = events.map { |e| e.payload["policy"] }

        BRANCH_POLICIES.filter_map do |branch, policies|
          next unless (policies - adopted_policies).empty?

          completion_turn = events.select { |e| policies.include?(e.payload["policy"]) }.map(&:turn).max
          { type: :policy_branch_completed, turn: completion_turn, civ: civ, branch: branch }
        end
      end
      .sort_by { |moment| moment[:turn] }
  end

  # Measured on army power rather than the game's own military might,
  # which the treasury inflates - a civilization banking gold would
  # otherwise show a build-up it never built.
  def army_power_swings
    armies = ArmyComposition.for(@game)

    civs_with_snapshots.flat_map do |civ|
      candidates = army_power_values(armies, civ).each_cons(2).filter_map do |(prev_turn, prev), (turn, value)|
        next if prev.to_i.zero?

        pct_change = (value - prev).to_f / prev
        next if pct_change.abs < MILITARY_MIGHT_SWING_THRESHOLD

        type = pct_change.negative? ? :army_power_collapse : :army_power_surge
        { type: type, civ: civ, from_turn: prev_turn, to_turn: turn, from: prev, to: value }
      end

      merge_consecutive_runs(candidates).map do |run|
        { type: run[:type], civ: run[:civ], turn: run[:from_turn], turn_end: run[:to_turn],
          from: run[:from], to: run[:to], pct_change: ((run[:to] - run[:from]).to_f / run[:from]).round(3) }
      end
    end.select { |moment| moment[:turn] > early_game_grace_period }.sort_by { |moment| moment[:turn] }
  end

  def happiness_swings
    metric_series = MetricSeries.for(@game)

    civs_with_snapshots.flat_map do |civ|
      candidates = metric_series.values("happiness", civ).each_cons(2).filter_map do |(prev_turn, prev), (turn, value)|
        next if prev.nil? || value.nil?

        delta = value - prev
        next if delta.abs < HAPPINESS_SWING_THRESHOLD

        type = delta.negative? ? :happiness_collapse : :happiness_surge
        { type: type, civ: civ, from_turn: prev_turn, to_turn: turn, from: prev, to: value }
      end

      merge_consecutive_runs(candidates).map do |run|
        { type: run[:type], civ: run[:civ], turn: run[:from_turn], turn_end: run[:to_turn],
          from: run[:from], to: run[:to], delta: run[:to] - run[:from] }
      end
    end.select { |moment| moment[:turn] > early_game_grace_period }.sort_by { |moment| moment[:turn] }
  end

  def unhappiness_periods
    metric_series = MetricSeries.for(@game)

    civs_with_snapshots.flat_map do |civ|
      metric_series.values("happiness", civ)
        .reject { |_turn, value| value.nil? }
        .chunk_while { |(_, v1), (_, v2)| v1.negative? == v2.negative? }
        .select { |chunk| chunk.first.last.negative? }
        .map { |chunk| { type: :unhappiness_period, civ: civ, turn: chunk.first.first, turn_end: chunk.last.first } }
    end.sort_by { |moment| moment[:turn] }
  end

  def snowballs(metric)
    metric_series = MetricSeries.for(@game)
    rolling = civs_with_snapshots.each_with_object({}) do |civ, h|
      h[civ] = rolling_slope(metric_series.values(metric, civ))
    end

    common_turns = rolling.values.map(&:keys).reduce(:&) || []
    return [] if common_turns.empty?

    pace_leader_runs(common_turns.sort, rolling)
      .select { |run| run[:end_turn] - run[:start_turn] >= SNOWBALL_MIN_STRETCH }
      .map do |run|
        { type: :snowball, civ: run[:civ], turn: run[:start_turn], turn_end: run[:end_turn],
          duration_turns: run[:end_turn] - run[:start_turn] }
      end
  end

  def nuclear_detonations
    of_type("nuclear_detonation")
      .map do |e|
        { type: :nuclear_detonation, turn: e.turn, civ: e.civ, city: e.payload["city"],
          bystander_war: e.payload["bystander_war"] }
      end
      .sort_by { |moment| moment[:turn] }
  end

  def city_state_ally_takeovers
    of_type("city_state_ally_changed")
      .select { |e| e.payload["old_ally"].present? && e.payload["new_ally"].present? }
      .map do |e|
        { type: :city_state_ally_takeover, turn: e.turn, city_state: e.payload["city_state"],
          from: e.payload["old_ally"], to: e.payload["new_ally"] }
      end
      .sort_by { |moment| moment[:turn] }
  end

  def influence_level_reached
    timeline = InfluenceTimeline.for(@game)

    civs_with_snapshots.flat_map do |civ|
      timeline.opponents(civ).flat_map do |opponent|
        timeline.level_changes(civ, opponent)
          .select { |change| INFLUENCE_TARGET_LEVELS.include?(change[:to]) }
          .map { |change| { type: :influence_level_reached, turn: change[:turn], civ: civ, opponent: opponent, level: change[:to] } }
      end
    end.sort_by { |moment| moment[:turn] }
  end

  # Living majors is the count of civs a turn's snapshots actually cover -
  # the logger emits no elimination event, so a civ dropping out of the
  # snapshot round is the only signal that it's gone.
  def cultural_victory_imminent
    of_type("snapshot").group_by(&:turn).sort.each_with_object([]) do |(turn, events), moments|
      living_majors = events.map(&:civ).uniq.size
      next if living_majors < 2

      events.each do |e|
        civs_influential_on = e.payload["civs_influential_on"]
        next unless civs_influential_on && civs_influential_on >= living_majors - 1
        next if moments.any? { |moment| moment[:civ] == e.civ }

        moments << { type: :cultural_victory_imminent, turn: turn, civ: e.civ,
                      civs_influential_on: civs_influential_on, living_majors: living_majors }
      end
    end.sort_by { |moment| moment[:turn] }
  end

  def congress_host_changes
    of_type("congress_host_changed")
      .map { |e| { type: :congress_host_change, turn: e.turn, from: e.payload["old_host"], to: e.payload["new_host"] } }
      .sort_by { |moment| moment[:turn] }
  end

  def united_nations_formed
    of_type("united_nations_formed")
      .map { |e| { type: :united_nations_formed, turn: e.turn } }
      .sort_by { |moment| moment[:turn] }
  end

  # A passed irrelevance vote removes a player from victory contention and
  # from the session itself, so every standing after it is a game short one
  # major. concede and scrap end the game outright and arrive as game_ended
  # instead.
  def players_declared_irrelevant
    of_type("mp_proposal_result")
      .select { |e| e.payload["type"] == "irrelevance" && e.payload["status"] == "passed" }
      .map do |e|
        { type: :player_declared_irrelevant, turn: e.turn, civ: e.payload["subject"],
          proposer: e.payload["owner"], yes_votes: e.payload["yes_votes"], no_votes: e.payload["no_votes"] }
      end
      .sort_by { |moment| moment[:turn] }
  end

  # Compares each snapshot's delegate votes against that same snapshot's
  # votes_needed, not the latest known threshold - the threshold itself
  # can move (more delegates enter as civs reach later eras).
  def diplomatic_victory_imminent
    of_type("congress_snapshot").sort_by(&:turn).each_with_object([]) do |e, moments|
      votes_needed = e.payload["votes_needed_for_diplo_victory"]
      next unless votes_needed

      Array(e.payload["delegates"]).each do |delegate|
        next if delegate["votes"].nil? || delegate["votes"] < votes_needed
        next if moments.any? { |moment| moment[:civ] == delegate["civ"] }

        moments << { type: :diplomatic_victory_imminent, turn: e.turn, civ: delegate["civ"],
                      votes: delegate["votes"], votes_needed: votes_needed }
      end
    end.sort_by { |moment| moment[:turn] }
  end

  def resolutions_passed
    CongressTimeline.for(@game).resolutions
      .select { |resolution| resolution[:outcome] == :passed }
      .map { |resolution| { type: :resolution_passed, turn: resolution[:outcome_turn],
                             resolution: resolution[:resolution], proposer: resolution[:proposer],
                             repeal: resolution[:repeal] } }
      .sort_by { |moment| moment[:turn] }
  end

  # A civ's snapshot only shows a capital change once its own turn is
  # processed, which can be a turn behind the city_captured event that
  # actually caused it - so the turn comes from that event when one is
  # found in the gap, and only falls back to the snapshot's own turn
  # otherwise (a capital lost some other way, e.g. razing).
  def capital_control_changes
    timeline = CapitalsTimeline.for(@game)
    captures = of_type("city_captured").select { |e| e.payload["capital"] }

    civs_with_snapshots.flat_map do |civ|
      timeline.series(civ).each_cons(2).flat_map do |prev, curr|
        gained = curr[:capitals] - prev[:capitals]
        lost = prev[:capitals] - curr[:capitals]

        gained.map { |owner| { type: :capital_gained, civ: civ, original_owner: owner,
                                turn: capture_turn(captures, "new_owner", civ, prev[:turn], curr[:turn]) } } +
          lost.map { |owner| { type: :capital_lost, civ: civ, original_owner: owner,
                                turn: capture_turn(captures, "old_owner", civ, prev[:turn], curr[:turn]) } }
      end
    end.sort_by { |moment| moment[:turn] }
  end

  def apollo_completions
    timeline = SpaceshipTimeline.for(@game)

    civs_with_snapshots.filter_map do |civ|
      first = timeline.series(civ).find { |entry| entry[:spaceship]["apollo"].to_i.positive? }
      next unless first

      { type: :apollo_completed, civ: civ, turn: first[:turn] }
    end.sort_by { |moment| moment[:turn] }
  end

  def spaceship_part_assemblies
    timeline = SpaceshipTimeline.for(@game)

    civs_with_snapshots.flat_map do |civ|
      timeline.series(civ).each_cons(2).flat_map do |prev, curr|
        SpaceshipTimeline::PARTS.filter_map do |part|
          next unless curr[:spaceship][part].to_i > prev[:spaceship][part].to_i

          { type: :spaceship_part_assembled, civ: civ, turn: curr[:turn], part: part, count: curr[:spaceship][part] }
        end
      end
    end.sort_by { |moment| moment[:turn] }
  end

  def science_victory_imminent
    timeline = SpaceshipTimeline.for(@game)

    civs_with_snapshots.filter_map do |civ|
      entry = timeline.series(civ).find { |e| e[:parts_assembled] >= SpaceshipTimeline::TOTAL_PARTS_REQUIRED - 1 }
      next unless entry

      { type: :science_victory_imminent, civ: civ, turn: entry[:turn], parts_assembled: entry[:parts_assembled] }
    end.sort_by { |moment| moment[:turn] }
  end

  # The debt a missing buffer represents is incurred in the opening and
  # called in later, so this fires at any point in the game. `captured_by`
  # and `against` are separate: the civilization that takes the corridor
  # city is frequently not the one it was a buffer against.
  def buffer_city_losses
    buffers = BufferCities.for(@game).by_plot

    of_type("city_captured").flat_map { |event|
      buffers.fetch(plot_of(event), [])
        .select { |buffer| buffer[:civ] == event.payload["old_owner"] }
        .map do |buffer|
          { type: :buffer_city_lost, turn: event.turn, civ: buffer[:civ],
            captured_by: event.payload["new_owner"], against: buffer[:rival], city: buffer[:city] }
        end
    }.sort_by { |moment| moment[:turn] }
  end

  # The one counter to a diplomatic victory the log reads straight from an
  # event: conquering a city-state removes its votes from the pool outright.
  # `votes_needed_before`/`after` read the nearest congress_snapshot on each
  # side, since the threshold itself can move for reasons other than this.
  def city_state_conquered
    of_type("city_captured")
      .select { |e| @game.city_state_civs.include?(e.payload["old_owner"]) }
      .map do |e|
        { type: :city_state_conquered, turn: e.turn, city_state: e.payload["old_owner"],
          city: e.payload["city"], conquered_by: e.payload["new_owner"],
          votes_needed_before: votes_needed_before(e.turn), votes_needed_after: votes_needed_after(e.turn) }
      end.sort_by { |moment| moment[:turn] }
  end

  def wars
    declared = war_declarations.map { |war_declared, peace| declared_war(war_declared, peace) }

    declared.each_with_index.map do |war, index|
      with_armies(war.merge(ongoing_wars: ongoing_wars(war, declared.first(index)), toll: @casualties.during(war),
                            first_blood: @casualties.first_blood(war), scale: @casualties.scale(war),
                            theatre: theatre(war)))
    end
  end

  # A battle's drama is not its body count but what it cost the side that
  # bled hardest - one clash's share of the stock it was drawn from.
  def battles
    Battles.for(@game).all.map { |battle| battle.merge(scale: battle_scale(battle)) }
  end

  def citadel_built(event)
    plot = event.payload.values_at("x", "y")
    place = TileOwnership.for(@game).owner(plot, turn: event.turn) if plot.all?

    { type: :citadel_built, turn: event.turn, civ: event.civ, city: place&.dig(:city),
      located: place&.dig(:source), ground_civ: place&.dig(:civ) }
  end

  # Losing a wonder race is the story the winning it already has a moment
  # for, so only the loss is surfaced - and only when the loser had put
  # real production behind it. A race abandoned before it was decided was a
  # change of plans, not a defeat. `turns_left` is the game's own estimate
  # of the distance the loser still had to cover.
  def wonder_races_lost
    WonderRaces.for(@game).races.flat_map do |race|
      race[:contenders]
        .select { |c| c[:outcome] == :lost && c[:production_invested] >= WONDER_RACE_MIN_INVESTED }
        .map { |c| wonder_race_lost(race, c) }
    end.sort_by { |moment| moment[:turn] }
  end

  # A race lost in full view of the winner's city is the sharpest version of
  # this moment, so the observation travels with it. `response` is filled for a
  # human contender only and says what the contender did; what it knew stays in
  # `observed_from_turn`, and neither may be written as the cause of the other.
  def wonder_race_lost(race, contender)
    observed = contender.slice(:observed_from_turn, :observed_turns, :observed_by,
                               :contender_human, :accelerated_on_turns, :response)

    { type: :wonder_race_lost, turn: race[:completed_turn], civ: contender[:civ], city: contender[:city],
      wonder: race[:wonder], wonder_name: race[:wonder_name], scale: contender[:scale],
      production_invested: contender[:production_invested],
      turns_left: contender[:turns_left_when_last_seen],
      winner: race[:winner][:civ], winner_city: race[:winner][:city],
      winner_finish: race[:winner_finish],
      winner_accelerated_on_turns: race[:winner_accelerated_on_turns] }.merge(observed)
  end

  # A marker technology reached on a suspiciously short tech count -
  # ResearchBeelines::MARKERS calibrates the bands. Restricted to
  # game.players because city-states "research" the same tech the same
  # turn as every major sharing the game's tech pool.
  def research_rushes
    beelines = ResearchBeelines.for(@game)

    @game.players.pluck(:civ).flat_map do |civ|
      beelines.markers_reached(civ).map { |m| { type: :research_marker_reached, civ: civ }.merge(m) }
    end.sort_by { |moment| moment[:turn] }
  end

  # The moment a wonder became a contest. Light on its own - a game has many
  # - it is texture for the entry its loss anchors.
  def wonder_races
    WonderRaces.for(@game).races.map do |race|
      { type: :wonder_race, turn: race[:contended_from_turn], wonder: race[:wonder],
        wonder_name: race[:wonder_name], winner: race[:winner][:civ],
        contenders: race[:contenders].map { |c| c[:civ] } }
    end.sort_by { |moment| moment[:turn] }
  end

  private

  # A war in which nobody exchanged a blow has no order of battle worth
  # reading: who stood where is not its story, the absence of it is.
  def with_armies(war)
    return war if war[:scale] == :bloodless

    armies = @order_of_battle.during(war).reject { |_civ, side| unrecorded?(side) }
    armies.any? ? war.merge(forces: armies) : war
  end

  # A city-state's units barely reach the log, so its side of a war reads
  # as an army of nothing. That is a fact about the record and not about
  # its strength, and a reader handed it draws the wrong one.
  def unrecorded?(side)
    side.values_at(:opening, :closing, :raised, :upgraded, :raised_civilian).all?(&:empty?)
  end

  # A side with no stock on record - a city-state's garrison, a barbarian
  # horde - cannot be read as broken or as untouched, so it is left out of
  # the judgment rather than guessed into either one. A side that lost too
  # few to make a battle on its own is left out too, because a few deaths
  # from a tiny stock make a large share of very little. Decisive wherever
  # a remaining side lost a real share of its stock; a battle with no such
  # side still stands, read as mere texture.
  def battle_scale(battle)
    fractions = battle[:losses].filter_map do |civ, lost|
      next if lost < Battles::MIN_LOSSES

      opening = @order_of_battle.soldiers_at(battle[:from_turn] - 1, civ)
      lost.to_f / opening if opening.positive?
    end

    :decisive if fractions.any? && fractions.max >= DECISIVE_BATTLE_SHARE
  end

  # A snapshot with no treasury cannot have the multiplier divided out,
  # so it takes no part in the comparison rather than being guessed at.
  def army_power_values(armies, civ)
    armies.series(civ).filter_map { |entry| [ entry[:turn], entry[:army_power] ] if entry[:army_power] }
  end

  def war_declarations
    declarations = of_type("war_declared").group_by { |e| team_pair(e.payload["attacker_team"], e.payload["defender_team"]) }
    peaces = of_type("peace_made").group_by { |e| team_pair(e.payload["team_a"], e.payload["team_b"]) }

    declarations.flat_map do |pair, wars|
      wars.each_with_index.map { |war_declared, index| [ war_declared, peaces[pair]&.[](index) ] }
    end.sort_by { |war_declared, _peace| war_declared.seq }
  end

  def cities_captured(attacker_civs, defender_civs, turn_declared, turn_peace)
    fronts = attacker_civs.product(defender_civs).flat_map { |pair| [ pair, pair.reverse ] }

    of_type("city_captured")
      .select { |e| in_window?(e.turn, turn_declared, turn_peace) && fronts.include?(e.payload.values_at("new_owner", "old_owner")) }
      .each_with_object(Hash.new(0)) { |e, counts| counts[e.payload["new_owner"]] += 1 }
  end

  def declared_war(war_declared, peace)
    attacker_civs = Array(war_declared.payload["attacker_civs"])
    defender_civs = Array(war_declared.payload["defender_civs"])

    { type: :war, turn: war_declared.turn, turn_peace: peace&.turn,
      attacker_civs: attacker_civs, defender_civs: defender_civs,
      cities_captured: cities_captured(attacker_civs, defender_civs, war_declared.turn, peace&.turn) }
  end

  # What the two sides were already fighting when this war opened. City-states
  # follow their ally into a war, so theirs are left out.
  def ongoing_wars(war, earlier)
    earlier.select { |other| other[:turn_peace].nil? || other[:turn_peace] > war[:turn] }
           .select { |other| belligerents(other).intersect?(belligerents(war)) }
           .reject { |other| belligerents(other).any? { |civ| @game.city_state_civs.include?(civ) } }
           .map { |other| other.slice(:turn, :attacker_civs, :defender_civs) }
  end

  def belligerents(war) = war[:attacker_civs] + war[:defender_civs]

  # Where a war's casualties fell is the only thing the log can say about
  # where it was fought. A border hex counts for both cities it lies
  # between, so the counts can add up to more than the toll.
  def theatre(war)
    placed = @casualties.places(war).filter_map { |place| tiles.candidates(place[:plot], turn: place[:turn]) }

    { cities: tallied(placed, :cities), lands: tallied(placed, :civs) } if placed.any?
  end

  def tallied(placed, key)
    placed.flat_map { |found| found[key] }.compact.tally.sort_by { |_name, count| -count }.to_h
  end

  def tiles = @tiles ||= TileOwnership.for(@game)

  def in_window?(turn, turn_declared, turn_peace)
    turn >= turn_declared && (turn_peace.nil? || turn <= turn_peace)
  end

  def capture_turn(captures, side, civ, prev_turn, curr_turn)
    captures.find { |e| e.turn.between?(prev_turn, curr_turn) && e.payload[side] == civ }&.turn || curr_turn
  end

  def votes_needed_before(turn)
    congress_snapshots.select { |e| e.turn < turn }.max_by(&:turn)&.payload&.[]("votes_needed_for_diplo_victory")
  end

  def votes_needed_after(turn)
    congress_snapshots.select { |e| e.turn >= turn }.min_by(&:turn)&.payload&.[]("votes_needed_for_diplo_victory")
  end

  def congress_snapshots
    of_type("congress_snapshot")
  end

  def plot_of(event)
    x, y = event.payload.values_at("x", "y")
    [ x, y ] if x && y
  end

  def of_type(event_type) = @log.of_type(event_type)

  def civs_with_snapshots
    of_type("snapshot").map(&:civ).uniq
  end

  def rolling_slope(values)
    values.reject { |_turn, value| value.nil? }.each_cons(SNOWBALL_WINDOW + 1).each_with_object({}) do |window, slopes|
      first_turn, first_value = window.first
      last_turn, last_value = window.last
      slopes[last_turn] = (last_value - first_value).to_f / (last_turn - first_turn)
    end
  end

  def pace_leader_runs(turns, rolling)
    runs = []

    turns.each do |turn|
      leader = rolling.max_by { |_civ, slopes| slopes[turn] }.first

      if runs.any? && runs.last[:civ] == leader
        runs.last[:end_turn] = turn
      else
        runs << { civ: leader, start_turn: turn, end_turn: turn }
      end
    end

    runs
  end

  def team_pair(a, b)
    [ a, b ].sort
  end

  def merge_consecutive_runs(candidates)
    runs = []

    candidates.each do |candidate|
      last = runs.last

      if last && last[:type] == candidate[:type] && last[:to_turn] == candidate[:from_turn]
        last[:to_turn] = candidate[:to_turn]
        last[:to] = candidate[:to]
      else
        runs << candidate.dup
      end
    end

    runs
  end

  def early_game_grace_period
    GameSpeed.for(@game).turns(EARLY_GAME_GRACE_PERIOD_STANDARD_TURNS)
  end
end
