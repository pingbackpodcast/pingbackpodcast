# frozen_string_literal: true

require "tmpdir"
require "open3"

module Pingback
  # Screenshots an HTML page with headless Chromium (share cards, moment art,
  # episode thumbnails), then converts to JPEG when the target ends in .jpg.
  module CardRenderer
    class Error < StandardError; end

    BROWSERS = %w[chromium google-chrome-stable google-chrome chromium-browser].freeze

    module_function

    def chrome
      BROWSERS.find { |b| system("command -v #{b} >/dev/null 2>&1") } or
        raise Error, "needs Chromium or Chrome on PATH"
    end

    # size: "1200,630". quality: JPEG quality when out ends in .jpg.
    def render(html, out, size:, quality: 84)
      Dir.mktmpdir do |dir|
        src = File.join(dir, "card.html")
        png = File.join(dir, "card.png")
        File.write(src, html)
        # A temp XDG_CONFIG_HOME keeps Arch's wrapper from adding the user's
        # chromium-flags.conf (--remote-debugging-port there keeps headless
        # Chromium running after the screenshot).
        ok = system({ "XDG_CONFIG_HOME" => dir }, chrome, "--headless", "--disable-gpu", "--hide-scrollbars",
                    "--force-device-scale-factor=1", "--allow-file-access-from-files", "--virtual-time-budget=8000",
                    "--window-size=#{size}", "--screenshot=#{png}", "file://#{src}", out: File::NULL, err: File::NULL)
        raise Error, "Chromium failed rendering #{out}" unless ok && File.exist?(png)

        if out.end_with?(".jpg", ".jpeg")
          system("magick", png, "-strip", "-quality", quality.to_s, out, exception: true)
        else
          FileUtils.cp(png, out)
        end
      end
      out
    end
  end
end
