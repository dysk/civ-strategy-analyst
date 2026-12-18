module ChroniclesHelper
  # Markdown of the chronicle with each drawn illustration in place of its
  # marker. A marker not drawn yet disappears.
  def chronicle_with_illustrations(chronicle)
    ChronicleIllustrations.new(chronicle.content).replace do |marker|
      next "" unless File.file?(IllustrateChronicle.image_path(chronicle, marker.index))

      "![#{marker.scene.delete("[]")}](#{illustration_game_chronicle_path(chronicle.game, chronicle, index: marker.index)})"
    end
  end
end
