require "test_helper"

class LekmodBranchPoliciesTest < ActiveSupport::TestCase
  # The game log carries the IDs from ids.yml. A branch listing any other ID
  # never closes, because that policy is never adopted.
  test "every branch policy is an ID the mod actually defines" do
    known_ids = YAML.safe_load_file(Rails.root.join("db/lekmod/35.3/ids.yml")).keys

    assert_equal [], LekmodBranchPolicies::BRANCHES.values.flatten - known_ids
  end
end
