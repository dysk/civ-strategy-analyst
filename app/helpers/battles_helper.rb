module BattlesHelper
  def casualty_tally(civ, lost, attackers)
    blamed = attackers[civ]
    return "#{civ}: #{lost}" if blamed.blank?

    "#{civ}: #{lost} (#{attacker_breakdown(blamed)})"
  end

  private

  def attacker_breakdown(blamed)
    blamed.sort.map { |attacker, count| "#{attacker}: #{count}" }.join(", ")
  end
end
