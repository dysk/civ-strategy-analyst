# When each golden age began and ended.
#
# The DLL calls one hook, PlayerSetGoldenAge, both when an age begins and
# when it ends, and the logger names every call golden_age_started. A
# civilization's events therefore alternate, begin then end. An age that is
# extended while it runs logs nothing.
class GoldenAges
  extend Projection

  def initialize(game)
    @log = game.event_log
  end

  # turn_end is the first turn the age no longer ran, nil if the log stops
  # before that.
  def all
    @all ||= @log.of_type("golden_age_started").group_by(&:civ).flat_map do |civ, events|
      events.each_slice(2).map { |began, ended| { civ: civ, turn: began.turn, turn_end: ended&.turn } }
    end
  end

  def for_civ(civ) = all.select { |age| age[:civ] == civ }
end
