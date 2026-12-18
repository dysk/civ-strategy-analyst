# The illustration markers a chronicle carries, each on a line of its own:
#
#   [[illustration era=ERA_MEDIEVAL: archers on burning city walls at dusk]]
#
# Each marker becomes an image prompt: its scene drawn in the style of its era.
class ChronicleIllustrations
  MARKER = /^\[\[illustration(?: era=(\w*))?: (.+?)\]\][ \t]*$/

  ANCIENT_STYLE = "ancient fresco, mosaic, muted earth pigments"
  FALLBACK_STYLE = "oil painting, chiaroscuro"
  MODERN_STYLE = "archival photograph, film grain, muted tones"
  STYLES = {
    "ERA_CLASSICAL" => ANCIENT_STYLE,
    "ERA_MEDIEVAL" => "gothic panel painting, tempera, gold leaf, flat perspective",
    "ERA_RENAISSANCE" => FALLBACK_STYLE,
    "ERA_INDUSTRIAL" => "engraving, lithograph, cross-hatching",
    "ERA_MODERN" => MODERN_STYLE,
    "ERA_POSTMODERN" => MODERN_STYLE,
    "ERA_FUTURE" => MODERN_STYLE
  }.freeze

  Marker = Data.define(:index, :era, :scene) do
    # The log never records ERA_ANCIENT, so a moment before the first era lead has no era.
    def style = era ? STYLES.fetch(era, FALLBACK_STYLE) : ANCIENT_STYLE

    def prompt = "#{scene}, #{style}"
  end

  def initialize(content)
    @content = content
  end

  def markers
    @content.scan(MARKER).each_with_index.map do |(era, scene), i|
      Marker.new(index: i + 1, era: era.presence, scene: scene)
    end
  end

  # The content with each marker swapped for what the block returns for it.
  def replace
    found = markers.each
    @content.gsub(MARKER) { yield found.next }
  end
end
