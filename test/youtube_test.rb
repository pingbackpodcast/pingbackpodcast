# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "uri"
require "tmpdir"
require_relative "buzzsprout_test" # FakeHttp
require_relative "../lib/pingback/youtube"

# The YouTube Data API: description, title, thumbnail and schedule for the
# video Descript uploaded, so nobody pastes anything into Studio.
class YoutubeTest < Minitest::Test
  TOKEN = [200, { "access_token" => "ya29.abc", "expires_in" => 3599 }].freeze

  def video(status: {}, snippet: {})
    { "items" => [{ "id" => "abcDEF12345",
                    "snippet" => { "title" => "Episode 9", "description" => "", "categoryId" => "28",
                                   "tags" => ["ruby"], "channelId" => "UCx", "thumbnails" => {} }.merge(snippet),
                    "status" => { "uploadStatus" => "processed", "privacyStatus" => "unlisted", "license" => "youtube",
                                  "embeddable" => true, "publicStatsViewable" => true,
                                  "madeForKids" => false, "selfDeclaredMadeForKids" => false }.merge(status),
                    "contentDetails" => { "duration" => "PT52M5S" } }] }
  end

  def client(http) = Pingback::Youtube.new(client_id: "cid", client_secret: "csecret", refresh_token: "1//rt", http: http)

  def test_reads_a_video_with_a_fresh_access_token
    http = FakeHttp.new(TOKEN, [200, video])
    v = client(http).video("abcDEF12345")
    assert_equal "Episode 9", v.dig("snippet", "title")
    token, get = http.requests
    assert_equal [:post, "https://oauth2.googleapis.com/token"], [token[:method], token[:url]]
    form = URI.decode_www_form(token[:body]).to_h
    assert_equal({ "grant_type" => "refresh_token", "refresh_token" => "1//rt", "client_id" => "cid", "client_secret" => "csecret" }, form)
    assert_equal :get, get[:method]
    assert_match %r{\Ahttps://www.googleapis.com/youtube/v3/videos\?}, get[:url]
    assert_match(/id=abcDEF12345/, get[:url])
    assert_match(/part=snippet%2Cstatus%2CcontentDetails/, get[:url])
    assert_equal "Bearer ya29.abc", get[:headers]["Authorization"]
  end

  def test_access_token_is_reused
    http = FakeHttp.new(TOKEN, [200, video], [200, video])
    yt = client(http)
    yt.video("abcDEF12345")
    yt.video("abcDEF12345")
    assert_equal 1, http.requests.count { |r| r[:url].include?("oauth2") }
  end

  def test_missing_video_says_which_account_to_use
    http = FakeHttp.new(TOKEN, [200, { "items" => [] }])
    error = assert_raises(Pingback::Youtube::Error) { client(http).video("nope") }
    assert_match(/nope/, error.message)
    assert_match(/youtube-login/, error.message)
  end

  def test_update_details_keeps_the_rest_of_the_snippet
    http = FakeHttp.new(TOKEN, [200, video], [200, {}])
    client(http).update_details("abcDEF12345", title: "Sam Ruby on Roundhouse", description: "Notes\n\n0:00 Welcome")
    put = http.requests.last
    assert_equal :put, put[:method]
    assert_match(/part=snippet(&|\z)/, put[:url])
    refute_match(/status/, put[:url], "never touches privacy here")
    body = JSON.parse(put[:body])
    assert_equal "abcDEF12345", body["id"]
    assert_equal({ "title" => "Sam Ruby on Roundhouse", "description" => "Notes\n\n0:00 Welcome",
                   "categoryId" => "28", "tags" => ["ruby"] }, body["snippet"])
  end

  # YouTube refuses < and > in titles and descriptions, titles over 100
  # characters and descriptions over 5000: catch it before anything is sent.
  def test_angle_brackets_are_swapped_for_lookalikes
    http = FakeHttp.new(TOKEN, [200, video], [200, {}])
    client(http).update_details("abcDEF12345", title: "Ruby <3", description: "A -> B")
    snippet = JSON.parse(http.requests.last[:body])["snippet"]
    assert_equal "Ruby ‹3", snippet["title"]
    assert_equal "A -› B", snippet["description"]
  end

  def test_too_long_title_or_description_is_refused_before_sending
    http = FakeHttp.new
    error = assert_raises(Pingback::Youtube::Error) { client(http).update_details("x", title: "t" * 101, description: "") }
    assert_match(/100/, error.message)
    assert_raises(Pingback::Youtube::Error) { client(http).update_details("x", title: "t", description: "d" * 5001) }
    assert_empty http.requests
  end

  def test_schedule_makes_it_private_with_publish_at_and_keeps_other_status
    http = FakeHttp.new(TOKEN, [200, video], [200, {}])
    client(http).schedule("abcDEF12345", Time.utc(2026, 12, 14, 10, 0, 0), now: Time.utc(2026, 12, 7))
    put = http.requests.last
    assert_match(/part=status(&|\z)/, put[:url])
    status = JSON.parse(put[:body])["status"]
    assert_equal "private", status["privacyStatus"]
    assert_equal "2026-12-14T10:00:00Z", status["publishAt"]
    assert_equal false, status["selfDeclaredMadeForKids"]
    assert_equal "youtube", status["license"]
    refute status.key?("uploadStatus"), "read-only fields are left out"
    refute status.key?("madeForKids")
  end

  def test_schedule_in_the_past_makes_it_public
    http = FakeHttp.new(TOKEN, [200, video], [200, {}])
    client(http).schedule("abcDEF12345", Time.utc(2026, 12, 1, 10), now: Time.utc(2026, 12, 7))
    status = JSON.parse(http.requests.last[:body])["status"]
    assert_equal "public", status["privacyStatus"]
    refute status.key?("publishAt")
  end

  def test_set_thumbnail_uploads_the_jpeg
    Dir.mktmpdir do |dir|
      path = File.join(dir, "t.jpg")
      File.binwrite(path, "JPEG")
      http = FakeHttp.new(TOKEN, [200, {}])
      client(http).set_thumbnail("abcDEF12345", path)
      post = http.requests.last
      assert_equal :post, post[:method]
      assert_equal "https://www.googleapis.com/upload/youtube/v3/thumbnails/set?videoId=abcDEF12345&uploadType=media", post[:url]
      assert_equal "image/jpeg", post[:headers]["Content-Type"]
      assert_equal "JPEG", post[:body]
    end
  end

  def test_thumbnail_over_two_megabytes_is_refused_before_upload
    Dir.mktmpdir do |dir|
      path = File.join(dir, "t.jpg")
      File.binwrite(path, "x" * (2 * 1024 * 1024 + 1))
      http = FakeHttp.new
      assert_raises(Pingback::Youtube::Error) { client(http).set_thumbnail("abcDEF12345", path) }
      assert_empty http.requests
    end
  end

  # bin/episode check reads the video through the API and wants the same
  # shape as yt-dlp's (availability, description, duration, chapters).
  def test_checklist_view_matches_yt_dlp_shape
    v = video(status: { "privacyStatus" => "private", "publishAt" => "2026-12-14T10:00:00Z" },
              snippet: { "description" => "Notes.\n\nChapters\n0:00 Welcome\n1:59 Rails\n1:02:03 Wrap-up\n" })["items"].first
    view = Pingback::Youtube.checklist_view(v)
    assert_equal "private", view["availability"]
    assert_equal "2026-12-14T10:00:00Z", view["publish_at"]
    assert_equal 3125, view["duration"]
    assert_equal [{ "start_time" => 0, "title" => "Welcome" }, { "start_time" => 119, "title" => "Rails" },
                  { "start_time" => 3723, "title" => "Wrap-up" }], view["chapters"]
    assert_includes view["description"], "Notes."
  end

  def test_expired_sign_in_says_to_log_in_again
    http = FakeHttp.new([400, { "error" => "invalid_grant", "error_description" => "Token has been expired or revoked." }])
    error = assert_raises(Pingback::Youtube::Error) { client(http).video("abcDEF12345") }
    assert_match(/youtube-login/, error.message)
  end

  def test_api_errors_are_explained
    http = FakeHttp.new(TOKEN, [403, { "error" => { "code" => 403, "message" => "Forbidden",
                                                    "errors" => [{ "reason" => "quotaExceeded" }] } }])
    error = assert_raises(Pingback::Youtube::Error) { client(http).video("abcDEF12345") }
    assert_match(/quota/i, error.message)
  end
end

# One-time sign-in per host (bin/episode youtube-login): consent URL with
# PKCE, then the code is swapped for a refresh token.
class YoutubeLoginTest < Minitest::Test
  def login(http = FakeHttp.new) = Pingback::Youtube::Login.new(client_id: "cid", client_secret: "csecret", http: http)

  def test_consent_url_asks_for_offline_youtube_access_with_pkce
    l = login
    url = URI(l.consent_url(redirect_uri: "http://127.0.0.1:8765/", state: "st"))
    q = URI.decode_www_form(url.query).to_h
    assert_equal "accounts.google.com", url.host
    assert_equal "cid", q["client_id"]
    assert_equal "http://127.0.0.1:8765/", q["redirect_uri"]
    assert_equal "code", q["response_type"]
    assert_equal "https://www.googleapis.com/auth/youtube", q["scope"]
    assert_equal "offline", q["access_type"]
    assert_equal "consent", q["prompt"]
    assert_equal "st", q["state"]
    assert_equal "S256", q["code_challenge_method"]
    expected = Base64.urlsafe_encode64(Digest::SHA256.digest(l.verifier), padding: false)
    assert_equal expected, q["code_challenge"]
  end

  def test_exchange_returns_the_refresh_token
    http = FakeHttp.new([200, { "access_token" => "a", "refresh_token" => "1//new" }])
    l = login(http)
    assert_equal "1//new", l.exchange("4/code", redirect_uri: "http://127.0.0.1:8765/")
    form = URI.decode_www_form(http.requests.first[:body]).to_h
    assert_equal "authorization_code", form["grant_type"]
    assert_equal "4/code", form["code"]
    assert_equal l.verifier, form["code_verifier"]
  end

  def test_exchange_without_refresh_token_is_an_error
    http = FakeHttp.new([200, { "access_token" => "a" }])
    assert_raises(Pingback::Youtube::Error) { login(http).exchange("4/code", redirect_uri: "http://127.0.0.1:1/") }
  end

  def test_reads_code_from_the_redirect_request_line
    assert_equal "4/abc", Pingback::Youtube::Login.code_from("GET /?state=st&code=4%2Fabc&scope=x HTTP/1.1", state: "st")
    assert_raises(Pingback::Youtube::Error) { Pingback::Youtube::Login.code_from("GET /?state=other&code=x HTTP/1.1", state: "st") }
    assert_raises(Pingback::Youtube::Error) { Pingback::Youtube::Login.code_from("GET /?error=access_denied&state=st HTTP/1.1", state: "st") }
  end
end
