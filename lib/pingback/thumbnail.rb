# frozen_string_literal: true

require "cgi"
require "yaml"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "episode_file"
require_relative "card_renderer"
require_relative "transcript"

module Pingback
  # Renders the episode thumbnail, assets/images/episodes/episode-N.jpg
  # (1280x720 JPEG): the site's facade image and, via `bin/episode sync`, the
  # YouTube thumbnail. A simple template in the site's colours: "Episode N",
  # the headline from `thumbnail_text:` (2-5 words), who's on, and the cover
  # art, or a still from the video at `thumbnail_frame: "m:ss"`.
  class Thumbnail
    class Error < StandardError; end

    SIZE = "1280,720"

    # A still at `seconds` into the video: yt-dlp finds the stream, ffmpeg
    # seeks to it and reads one frame (nothing else is downloaded).
    def self.grab_frame(youtube_id, seconds, out)
      url, st = Open3.capture2("yt-dlp", "-g", "-f", "bv*[height<=1080]/bv*", "--no-warnings",
                               "https://www.youtube.com/watch?v=#{youtube_id}", err: File::NULL)
      raise Error, "yt-dlp couldn't find the video stream for #{youtube_id}" unless st.success?

      ok = system("ffmpeg", "-loglevel", "error", "-y", "-ss", seconds.to_s, "-i", url.lines.first.strip,
                  "-frames:v", "1", "-q:v", "2", out)
      raise Error, "ffmpeg couldn't grab a frame at #{seconds}s" unless ok && File.exist?(out)
    end

    def initialize(root:, render: ->(html, out, size) { CardRenderer.render(html, out, size: size, quality: 86) },
                   frame: ->(id, seconds, out) { Thumbnail.grab_frame(id, seconds, out) })
      @root, @render, @frame = root, render, frame
    end

    def run(number)
      ep = EpisodeFile.find(@root, number) or raise Error, "no post for episode #{number} in _posts/"
      headline = ep["thumbnail_text"].to_s.strip
      raise Error, "episode #{number} needs thumbnail_text: (2-5 words for the thumbnail headline)" if headline.empty?

      dir = File.join(@root, "assets/images/episodes")
      FileUtils.mkdir_p(dir)
      out = File.join(dir, "episode-#{number}.jpg")
      Dir.mktmpdir do |tmp|
        picture = File.join(@root, "assets/images/cover.jpg")
        if ep["thumbnail_frame"]
          raise Error, "episode #{number} has no youtube_id for thumbnail_frame" unless ep["youtube_id"]

          picture = File.join(tmp, "frame.jpg")
          @frame.call(ep["youtube_id"], Transcript.seconds(ep["thumbnail_frame"].to_s), picture)
        end
        @render.call(html(ep, headline, picture, framed: !!ep["thumbnail_frame"]), out, SIZE)
      end
      out
    end

    private

    def h(text) = CGI.escapeHTML(text.to_s)

    def who(ep)
      guests = Array(ep["guests"])
      return "with #{guests.join(' & ')}" if guests.any?

      config = YAML.safe_load_file(File.join(@root, "_config.yml")) || {}
      Array(config["hosts"]).map { |x| x["name"].to_s.split.first }.join(" & ")
    end

    def html(ep, headline, picture, framed:)
      size = headline.length > 28 ? 88 : headline.length > 16 ? 108 : 136
      fit = framed ? "cover" : "cover; object-position: 50% 45%"
      <<~HTML
        <!doctype html>
        <html><head><meta charset="utf-8">
        <link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Archivo:wdth,wght@62..125,100..900&display=block">
        <style>
          * { margin: 0; box-sizing: border-box; }
          html, body { width: 1280px; height: 720px; overflow: hidden; }
          body { position: relative; background: #14161f; color: #e8ebf5; font-family: "Archivo", sans-serif; }
          .pic { position: absolute; top: 0; right: 0; width: 600px; height: 720px; object-fit: #{fit};
                 border-left: 8px solid #e8436b; }
          .text { position: absolute; left: 64px; top: 48px; bottom: 44px; width: 600px;
                  display: flex; flex-direction: column; }
          .main { margin: auto 0; }
          .ep { font-variation-settings: "wdth" 125; font-weight: 850; font-size: 44px; color: #ff7d99; }
          .headline { margin-top: 18px; font-variation-settings: "wdth" 112; font-weight: 900;
                      line-height: 0.98; letter-spacing: -0.02em; text-wrap: balance; }
          .who { margin-top: 30px; font-weight: 700; font-size: 40px; color: #e0b060; }
          .show { flex: none; font-variation-settings: "wdth" 125; font-weight: 800; font-size: 28px; color: #9aa3bd; }
        </style></head>
        <body>
          <img class="pic" src="file://#{picture}">
          <div class="text">
            <div class="main">
              <div class="ep">Episode #{h ep['episode']}</div>
              <div class="headline" style="font-size: #{size}px">#{h headline}</div>
              <div class="who">#{h who(ep)}</div>
            </div>
            <div class="show">Pingback Podcast</div>
          </div>
        </body></html>
      HTML
    end
  end
end
