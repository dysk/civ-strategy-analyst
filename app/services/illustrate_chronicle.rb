# Draws the illustrations a chronicle marks and saves them as
# <dir>/<chronicle id>/<marker index>.jpg. A failed image is reported and
# skipped, so the rest of the chronicle still gets its pictures.
class IllustrateChronicle
  Result = Struct.new(:paths, :failures, keyword_init: true)

  DIR = Rails.root.join("storage/illustrations")

  attr_reader :dir

  def initialize(chronicle, image_client: ImageClient.new, dir: DIR)
    @chronicle = chronicle
    @image_client = image_client
    @dir = File.join(dir, chronicle.id.to_s)
  end

  def call
    result = Result.new(paths: [], failures: {})
    ChronicleIllustrations.new(@chronicle.content).markers.each { |marker| draw(marker, result) }
    result
  end

  private

  def draw(marker, result)
    image = @image_client.call(prompt: marker.prompt)
    result.paths << write(marker.index, image)
  rescue ImageClient::Error => e
    result.failures[marker.index] = e.message
  end

  def write(index, image)
    FileUtils.mkdir_p(@dir)
    path = File.join(@dir, "#{index}.jpg")
    File.binwrite(path, image)
    path
  end
end
