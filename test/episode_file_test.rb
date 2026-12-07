# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "../lib/pingback/episode_file"

class EpisodeFileSetTest < Minitest::Test
  def test_date_string_ignores_a_trailing_comment
    Dir.mktmpdir do |dir|
      path = File.join(dir, "2026-10-30-episode-4.md")
      File.write(path, "---\ndate: 2026-10-30 23:00:00 -0700  # TODO: confirm\nepisode: 4\n---\n")
      assert_equal "2026-10-30 23:00:00 -0700", Pingback::EpisodeFile.new(path).date_string
    end
  end

  def test_set_adds_or_replaces_a_key_without_touching_the_rest
    Dir.mktmpdir do |dir|
      path = File.join(dir, "2026-10-23-episode-4.md")
      File.write(path, "---\ntitle: \"Four\"\nepisode: 4\nchapters:\n  - { t: \"0:00\", title: \"Hi\" }\n---\nBody\n")
      Pingback::EpisodeFile.new(path).set!("buzzsprout_id", 123)
      Pingback::EpisodeFile.new(path).set!("buzzsprout_id", 456)
      assert_equal "---\ntitle: \"Four\"\nepisode: 4\nbuzzsprout_id: 456\nchapters:\n  - { t: \"0:00\", title: \"Hi\" }\n---\nBody\n", File.read(path)
    end
  end
end
