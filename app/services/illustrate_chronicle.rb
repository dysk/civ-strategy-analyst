# Draws the illustrations a chronicle marks and saves them as
# <dir>/<chronicle id>/<marker index>.jpg. A failed image is reported and
# skipped, so the rest of the chronicle still gets its pictures.
class IllustrateChronicle
  Result = Struct.new(:paths, :failures, keyword_init: true)

  attr_reader :dir

  def self.image_path(chronicle, index, dir: Rails.configuration.x.illustrations_dir)
    File.join(dir, chronicle.id.to_s, "#{index}.jpg")
  end

  def initialize(chronicle, image_client: ImageClient.new, dir: Rails.configuration.x.illustrations_dir)
    @chronicle = chronicle
    @image_client = image_client
    @base_dir = dir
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
    path = self.class.image_path(@chronicle, index, dir: @base_dir)
    File.binwrite(path, image)
    path
  end
end
