# frozen_string_literal: true

module Pingback
  # bin/episode ship N: everything after the host's "ship it", in an order
  # that never leaves things half-done in public. Buzzsprout and YouTube
  # stay private until their scheduled time, and the page is held back by
  # its future date until the release timer deploys it.
  #
  #   1. the episode is committed and bin/ci passes
  #   2. sync: Buzzsprout notes/chapters/tags, YouTube title/description/thumbnail
  #   3. publish: Buzzsprout and YouTube scheduled for the post's date
  #   4. git push (pre-push runs bin/ci again; the push arms the release timer)
  class Ship
    class Error < StandardError; end

    def initialize(git_clean:, ci:, sync:, publish:, push:, out: $stdout)
      @git_clean, @ci, @sync, @publish, @push, @out = git_clean, ci, sync, publish, push, out
    end

    def run(number)
      raise Error, "there are uncommitted changes; commit the episode first, then ship" unless @git_clean.call

      step("Checks (bin/ci)") { @ci.call or raise Error, "bin/ci failed; fix that first (nothing was changed on Buzzsprout or YouTube)" }
      step("Buzzsprout and YouTube details") { @sync.call(number) }
      step("Schedule on Buzzsprout and YouTube") { @publish.call(number) }
      step("Push the website") { @push.call or raise Error, "git push failed; Buzzsprout and YouTube are scheduled, so fix the push and run `git push`" }
      @out.puts "\nEpisode #{number} is scheduled everywhere. Run `bin/episode check #{number}` to see the checklist."
    end

    private

    def step(name)
      @out.puts "== #{name}"
      yield
    end
  end
end
