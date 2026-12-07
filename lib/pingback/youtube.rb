# frozen_string_literal: true

require "json"
require "uri"
require "time"
require "base64"
require "digest"
require "securerandom"
require_relative "http"

module Pingback
  # YouTube Data API v3 for the video the host exported from Descript: title, description
  # (notes + chapters), thumbnail and the release schedule. Never uploads
  # video. Authorised as the Pingback Podcast Google account (Google Cloud
  # project "Pingback Podcast"): client id/secret and one refresh token,
  # shared by both hosts (see Secrets and `bin/episode keys`).
  class Youtube
    class Error < StandardError; end

    TOKEN_URL = "https://oauth2.googleapis.com/token"
    API = "https://www.googleapis.com/youtube/v3"
    UPLOAD = "https://www.googleapis.com/upload/youtube/v3"
    SCOPE = "https://www.googleapis.com/auth/youtube"
    SNIPPET_KEYS = %w[title description categoryId tags defaultLanguage defaultAudioLanguage].freeze
    STATUS_KEYS = %w[privacyStatus publishAt license embeddable publicStatsViewable
                     selfDeclaredMadeForKids containsSyntheticMedia].freeze
    MAX_THUMBNAIL = 2 * 1024 * 1024
    RELOGIN = "sign in again with `bin/episode youtube-login` (as the Pingback Podcast Google account)"

    # A video from the API in the shape `bin/episode check` reads (as from
    # yt-dlp), plus publish_at when it's scheduled.
    def self.checklist_view(video)
      description = video.dig("snippet", "description").to_s
      chapters = description.lines.filter_map do |l|
        m = l.strip.match(/\A((?:\d+:)?\d{1,2}:\d{2})\s+(.+)\z/) or next
        { "start_time" => m[1].split(":").map(&:to_i).reduce(0) { |a, b| a * 60 + b }, "title" => m[2].strip }
      end
      iso = video.dig("contentDetails", "duration").to_s.match(/PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?/)
      duration = iso ? (iso[1].to_i * 3600) + (iso[2].to_i * 60) + iso[3].to_i : 0
      { "id" => video["id"], "availability" => video.dig("status", "privacyStatus"),
        "publish_at" => video.dig("status", "publishAt"), "title" => video.dig("snippet", "title"),
        "description" => description, "duration" => duration, "chapters" => chapters }
    end

    def initialize(client_id:, client_secret:, refresh_token:, http: Http)
      @client_id, @client_secret, @refresh_token, @http = client_id, client_secret, refresh_token, http
    end

    # The video's snippet, status and contentDetails (private videos too).
    def video(id)
      res = api(:get, "#{API}/videos?#{URI.encode_www_form(part: 'snippet,status,contentDetails', id: id)}")
      Array(res["items"]).first or
        raise Error, "YouTube has no video #{id} on this channel; check the link, or #{RELOGIN}"
    end

    # YouTube refuses < and > in titles and descriptions.
    def self.clean(text) = text.to_s.tr("<>", "‹›")

    # Raises before anything is sent if YouTube would refuse the text.
    def self.check_details!(title, description)
      raise Error, "the title is #{title.length} characters; YouTube allows 100" if clean(title).length > 100
      raise Error, "the YouTube description is #{description.length} characters; YouTube allows 5000" if clean(description).length > 5000
    end

    # Title and description only; the rest of the snippet stays as it is.
    def update_details(id, title:, description:)
      self.class.check_details!(title, description)
      snippet = video(id).fetch("snippet").slice(*SNIPPET_KEYS)
                         .merge("title" => self.class.clean(title), "description" => self.class.clean(description))
      api(:put, "#{API}/videos?part=snippet", JSON.generate("id" => id, "snippet" => snippet))
    end

    # Private with publishAt (YouTube makes it public then), or public now if
    # the time has passed. Other status settings are kept.
    def schedule(id, at, now: Time.now)
      status = video(id).fetch("status").slice(*STATUS_KEYS)
      if at > now
        status.merge!("privacyStatus" => "private", "publishAt" => at.utc.iso8601)
      else
        status.delete("publishAt")
        status["privacyStatus"] = "public"
      end
      api(:put, "#{API}/videos?part=status", JSON.generate("id" => id, "status" => status))
    end

    def set_thumbnail(id, path)
      raise Error, "#{path} is over YouTube's 2 MB thumbnail limit" if File.size(path) > MAX_THUMBNAIL

      api(:post, "#{UPLOAD}/thumbnails/set?#{URI.encode_www_form(videoId: id, uploadType: 'media')}",
          File.binread(path), type: "image/jpeg")
    end

    private

    def access_token
      @access_token ||= begin
        res = @http.call(:post, TOKEN_URL, headers: { "Content-Type" => "application/x-www-form-urlencoded" },
                                           body: URI.encode_www_form(grant_type: "refresh_token", refresh_token: @refresh_token,
                                                                     client_id: @client_id, client_secret: @client_secret))
        data = parse_body(res)
        unless (200..299).cover?(res.status) && data["access_token"]
          raise Error, "YouTube sign-in failed (#{data['error_description'] || data['error'] || res.status}); #{RELOGIN}"
        end

        data["access_token"]
      end
    end

    def api(method, url, body = nil, type: "application/json")
      headers = { "Authorization" => "Bearer #{access_token}", "Accept" => "application/json" }
      headers["Content-Type"] = type if body
      res = @http.call(method, url, headers: headers, body: body)
      data = parse_body(res)
      return data if (200..299).cover?(res.status)

      reasons = Array(data.dig("error", "errors")).map { |e| e["reason"] }
      message = data.dig("error", "message") || res.body.to_s[0, 200]
      hint = if reasons.include?("quotaExceeded") then " (the daily API quota is used up; try again tomorrow)"
             elsif res.status == 401 then "; #{RELOGIN}"
             elsif res.status == 403 then " (is the signed-in account the channel's owner or a manager? #{RELOGIN})"
             else ""
             end
      raise Error, "YouTube returned #{res.status}: #{message}#{hint}"
    end

    def parse_body(res)
      res.body.to_s.strip.empty? ? {} : JSON.parse(res.body)
    rescue JSON::ParserError
      {}
    end

    # The one-time OAuth consent (installed app, loopback redirect, PKCE).
    class Login
      AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"

      attr_reader :verifier

      def initialize(client_id:, client_secret:, http: Http)
        @client_id, @client_secret, @http = client_id, client_secret, http
        @verifier = SecureRandom.urlsafe_base64(48)
      end

      def consent_url(redirect_uri:, state:)
        challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(@verifier), padding: false)
        "#{AUTH_URL}?" + URI.encode_www_form(
          client_id: @client_id, redirect_uri: redirect_uri, response_type: "code", scope: SCOPE,
          access_type: "offline", prompt: "consent", state: state,
          code_challenge: challenge, code_challenge_method: "S256"
        )
      end

      # Swaps the code for a refresh token.
      def exchange(code, redirect_uri:)
        res = @http.call(:post, TOKEN_URL, headers: { "Content-Type" => "application/x-www-form-urlencoded" },
                                           body: URI.encode_www_form(grant_type: "authorization_code", code: code,
                                                                     redirect_uri: redirect_uri, code_verifier: @verifier,
                                                                     client_id: @client_id, client_secret: @client_secret))
        data = res.body.to_s.empty? ? {} : JSON.parse(res.body)
        data["refresh_token"] or raise Error, "Google gave no refresh token (#{data['error_description'] || data['error'] || res.status})"
      end

      # The code from the browser's redirect ("GET /?code=…&state=… HTTP/1.1").
      def self.code_from(request_line, state:)
        query = request_line.to_s[%r{\AGET /\??([^ ]*)}, 1].to_s
        params = URI.decode_www_form(query).to_h
        raise Error, "Google sign-in was refused: #{params['error']}" if params["error"]
        raise Error, "sign-in reply didn't match this login (state mismatch); run it again" unless params["state"] == state

        params["code"] or raise Error, "sign-in reply had no code"
      end
    end
  end
end
