ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    include ActiveSupport::Testing::TimeHelpers

    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Workers have their own databases, so two of them can hand out the same
    # chronicle id; each draws its illustrations in a directory of its own.
    Rails.configuration.x.illustrations_dir = Rails.root.join("tmp/illustrations")
    parallelize_setup { |worker| Rails.configuration.x.illustrations_dir = Rails.root.join("tmp/illustrations-#{worker}") }

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...

    # The test environment caches nothing, so a test about caching brings its
    # own store.
    def with_cache
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      yield
    ensure
      Rails.cache = original
    end
  end
end
