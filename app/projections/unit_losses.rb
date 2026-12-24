# What a unit_lost row says about itself, where the log says anything.
#
# unit_lost fires on every unit removal whatever the reason, and the
# in-game hook cannot tell them apart - separating a spent caravan from a
# dead one needs the whole file. civ-narrative-logger's
# tools/reconcile-unit-lost.jq joins the file afterwards and writes
# `cause`, `confidence` and `killer` on every removal.
#
# Its `inferred` rows are not read. They blame barbarians for whatever no
# other rule explains, but the game records a combat death whoever dealt it
# (CvUnit::setDamage), so a removal without that record was seldom a fight.
# Most are units their owner disbanded.
#
# The game logs an upgrade itself as unit_upgraded and removes the old unit
# to make its replacement, so every log can name that cause.
class UnitLosses
  extend Projection

  NOTHING = {}.freeze
  UPGRADED = { "cause" => "upgraded", "confidence" => "confirmed" }.freeze

  def initialize(game)
    @log = game.event_log
  end

  # :killed, :expended, :founded_city, :city_captured, :used_up, :upgraded
  # or :unknown - nil where this row cannot answer.
  def cause(event) = classified(event)["cause"]&.to_sym

  # :confirmed, or nil where this row cannot answer.
  def confidence(event) = classified(event)["confidence"]&.to_sym

  # Whoever the record names as having taken the unit off the map, which
  # for a civilian lost with its city is the captor rather than a killer.
  def killer(event) = classified(event).values_at("killer", "captured_by").compact.first

  private

  def classified(event)
    return UPGRADED if upgraded.include?(event.seq)

    confirmed?(event) ? event.payload : NOTHING
  end

  def confirmed?(event) = event.payload["confidence"] == "confirmed"

  # The log says how many of a type were upgraded on a turn but not which
  # units they were, so each upgrade claims one loss no record confirmed.
  def upgraded
    @upgraded ||= begin
      budget = @log.of_type("unit_upgraded").map { |event| unit_key(event, "from") }.tally

      losses.reject { |event| confirmed?(event) }
            .group_by { |event| unit_key(event, "unit") }
            .flat_map { |key, events| events.first(budget.fetch(key, 0)) }
            .to_set(&:seq)
    end
  end

  def unit_key(event, field) = [ event.civ, event.turn, event.payload[field] ]

  def losses = @losses ||= @log.of_type("unit_lost")
end
