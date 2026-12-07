# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/pingback/thumbnail"

# `bin/episode thumbnail N` renders the episode's thumbnail (1280x720, used
# on YouTube and the site) from a simple template: "Episode N", a short
# headline (`thumbnail_text:`), who's on, and the cover art or a still from
# the video (`thumbnail_frame:`).
class ThumbnailTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@root, "_posts"))
    File.write(File.join(@root, "_config.yml"), <<~YML)
      hosts:
        - { name: "Joel Gaff Jr." }
        - { name: "Greg Molnar" }
    YML
    write_post("thumbnail_text: \"Rails as a 4GL\"\nguests: [\"Sam Ruby\"]\n")
    @rendered = []
    @frames = []
  end

  def teardown = FileUtils.remove_entry(@root)

  def write_post(extra)
    File.write(File.join(@root, "_posts/2026-12-14-episode-9.md"),
               "---\ntitle: \"Sam Ruby on Roundhouse\"\nepisode: 9\nyoutube_id: abcDEF12345\n#{extra}---\n")
  end

  def thumbnail
    render = lambda do |html, out, size|
      @rendered << [html, size]
      File.write(out, "JPEG")
    end
    frame = ->(id, seconds, out) { @frames << [id, seconds]; File.write(out, "FRAME") }
    Pingback::Thumbnail.new(root: @root, render: render, frame: frame)
  end

  def test_renders_a_1280x720_jpeg_for_the_site_and_youtube
    path = thumbnail.run(9)
    assert_equal File.join(@root, "assets/images/episodes/episode-9.jpg"), path
    assert_equal "JPEG", File.read(path)
    assert_equal "1280,720", @rendered.first.last
  end

  def test_shows_episode_number_headline_and_guest
    thumbnail.run(9)
    html = @rendered.first.first
    assert_includes html, "Episode 9"
    assert_includes html, "Rails as a 4GL"
    assert_includes html, "Sam Ruby"
    assert_includes html, "cover.jpg"
    assert_empty @frames
  end

  def test_without_guests_names_the_hosts
    write_post("thumbnail_text: \"Ruby & remote work\"\n")
    thumbnail.run(9)
    html = @rendered.first.first
    assert_includes html, "Joel &amp; Greg"
    assert_includes html, "Ruby &amp; remote work"
  end

  def test_thumbnail_frame_uses_a_still_from_the_video
    write_post("thumbnail_text: \"Rails as a 4GL\"\nthumbnail_frame: \"12:34\"\n")
    thumbnail.run(9)
    assert_equal [["abcDEF12345", 754]], @frames
    assert_match(/frame\.jpg/, @rendered.first.first)
    refute_includes @rendered.first.first, "cover.jpg"
  end

  def test_headline_is_required
    write_post("")
    error = assert_raises(Pingback::Thumbnail::Error) { thumbnail.run(9) }
    assert_match(/thumbnail_text/, error.message)
  end

  def test_long_headlines_get_smaller_type
    write_post("thumbnail_text: \"Short\"\n")
    thumbnail.run(9)
    write_post("thumbnail_text: \"A much longer headline than usual\"\n")
    thumbnail.run(9)
    sizes = @rendered.map { |html, _| html[/style="font-size: (\d+)px"/, 1].to_i }
    assert_operator sizes.first, :>, sizes.last
  end

  def test_missing_episode_is_an_error
    assert_raises(Pingback::Thumbnail::Error) { thumbnail.run(1) }
  end
end
