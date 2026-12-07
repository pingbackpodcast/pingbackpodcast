# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require_relative "../lib/pingback/ship"

# `bin/episode ship N`, run on the host's "ship it": checks, then Buzzsprout
# and YouTube details, then the schedule on both, then the push (the release
# timer deploys the page at release time). Stops at the first failure.
class ShipTest < Minitest::Test
  def setup
    @log = []
    @clean = true
    @ci = true
  end

  def ship
    Pingback::Ship.new(
      git_clean: -> { @clean },
      ci: -> { @log << :ci; @ci },
      sync: ->(n) { @log << [:sync, n] },
      publish: ->(n) { @log << [:publish, n] },
      push: -> { @log << :push; true },
      out: (@out = StringIO.new)
    )
  end

  def test_runs_every_step_in_order
    ship.run(9)
    assert_equal [:ci, [:sync, 9], [:publish, 9], :push], @log
    assert_match(/Episode 9 is scheduled everywhere/, @out.string)
  end

  def test_uncommitted_work_stops_it_before_anything_runs
    @clean = false
    error = assert_raises(Pingback::Ship::Error) { ship.run(9) }
    assert_match(/commit/, error.message)
    assert_empty @log
  end

  def test_failed_ci_stops_it_before_any_platform_changes
    @ci = false
    assert_raises(Pingback::Ship::Error) { ship.run(9) }
    assert_equal [:ci], @log
  end

  def test_a_failed_sync_stops_before_scheduling
    s = Pingback::Ship.new(git_clean: -> { true }, ci: -> { true },
                           sync: ->(_) { raise Pingback::Ship::Error, "Buzzsprout returned 500" },
                           publish: ->(_) { flunk "must not schedule" }, push: -> { flunk "must not push" },
                           out: StringIO.new)
    error = assert_raises(Pingback::Ship::Error) { s.run(9) }
    assert_match(/500/, error.message)
  end

  def test_failed_push_is_reported
    s = Pingback::Ship.new(git_clean: -> { true }, ci: -> { true }, sync: ->(_) {}, publish: ->(_) {},
                           push: -> { false }, out: StringIO.new)
    error = assert_raises(Pingback::Ship::Error) { s.run(9) }
    assert_match(/git push/, error.message)
  end
end
