# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "tmpdir"
require_relative "../lib/pingback/buzzsprout"
require_relative "../lib/pingback/secrets"

# Phase 6: Buzzsprout API client + 1Password secrets (no network in tests).
class FakeHttp
  Response = Struct.new(:status, :body, :headers)
  attr_reader :requests

  def initialize(*responses) = (@responses = responses; @requests = [])

  def call(method, url, headers: {}, body: nil)
    @requests << { method: method, url: url, headers: headers, body: body }
    status, payload = @responses.shift || [200, {}]
    Response.new(status, payload.is_a?(String) ? payload : JSON.generate(payload), {})
  end
end

class BuzzsproutTest < Minitest::Test
  def client(http) = Pingback::Buzzsprout.new(podcast_id: "2443886", token: "tok", http: http)

  def test_reads_an_episode_with_token_auth
    http = FakeHttp.new([200, { "id" => 19975498, "title" => "Ep 3", "private" => false }])
    ep = client(http).episode(19975498)
    assert_equal "Ep 3", ep["title"]
    req = http.requests.first
    assert_equal [:get, "https://www.buzzsprout.com/api/2443886/episodes/19975498"], [req[:method], req[:url]]
    assert_equal "Token token=tok", req[:headers]["Authorization"]
    assert_match(/Pingback/, req[:headers]["User-Agent"])
  end

  def test_creates_a_private_episode
    http = FakeHttp.new([201, { "id" => 1 }])
    client(http).create_episode("title" => "Ep 4", "private" => true, "episode_number" => 4)
    req = http.requests.first
    assert_equal :post, req[:method]
    assert_equal({ "title" => "Ep 4", "private" => true, "episode_number" => 4 }, JSON.parse(req[:body]))
  end

  def test_updates_episode_fields
    http = FakeHttp.new([200, { "id" => 1 }])
    client(http).update_episode(1, "private" => false)
    assert_equal :patch, http.requests.first[:method]
  end

  def test_replaces_chapters
    http = FakeHttp.new([200, []])
    client(http).replace_chapters(1, [{ "t" => "0:00", "title" => "Welcome" }, { "t" => "1:02:05", "title" => "Wrap" }])
    req = http.requests.first
    assert_equal [:put, "https://www.buzzsprout.com/api/2443886/episodes/1/chapters"], [req[:method], req[:url]]
    assert_equal({ "chapters" => [{ "title" => "Welcome", "start_time" => "00:00:00" },
                                  { "title" => "Wrap", "start_time" => "01:02:05" }] }, JSON.parse(req[:body]))
  end

  def test_uploads_media_in_three_steps
    Dir.mktmpdir do |dir|
      file = File.join(dir, "episode.mp3")
      File.binwrite(file, "AUDIO")
      http = FakeHttp.new([201, { "upload" => { "id" => "up1", "multipart" => false, "upload_url" => "https://up.example/x" } }],
                          [200, ""], [200, { "id" => 1 }])
      client(http).upload(1, file)
      start, put, complete = http.requests
      assert_equal({ "filename" => "episode.mp3", "type" => "audio/mpeg", "byte_size" => 5 }, JSON.parse(start[:body]))
      assert_equal [:put, "https://up.example/x", "AUDIO"], [put[:method], put[:url], put[:body]]
      refute put[:headers].key?("Authorization"), "never send the Buzzsprout token to the upload host"
      assert_equal "https://www.buzzsprout.com/api/2443886/episodes/1/uploads/up1/complete", complete[:url]
    end
  end

  def test_api_errors_raise_with_the_message
    http = FakeHttp.new([422, { "error" => { "message" => "chapters must be an array" } }])
    error = assert_raises(Pingback::Buzzsprout::Error) { client(http).replace_chapters(1, []) }
    assert_match(/422.*chapters must be an array/, error.message)
  end
end

class SecretsTest < Minitest::Test
  NO_KEY = "/nonexistent/op-service-account-token"

  def test_reads_from_1password_vault_item
    calls = []
    runner = ->(*cmd) { calls << cmd; ["s3cret\n", true] }
    assert_equal "s3cret", Pingback::Secrets.new(runner: runner, env: {}, key_file: NO_KEY, token_dir: NO_KEY).fetch(:buzzsprout)
    assert_equal [["op", "read", "op://Pingback Podcast/Descript/Buzzsprout API token"]], calls
  end

  def test_environment_variable_wins
    runner = ->(*) { flunk "op should not run" }
    assert_equal "envtok", Pingback::Secrets.new(runner: runner, env: { "PINGBACK_BUZZSPROUT_TOKEN" => "envtok" }).fetch(:buzzsprout)
  end

  def test_explains_how_to_fix_a_failed_read
    runner = ->(*) { ["", false] }
    error = assert_raises(Pingback::Secrets::Error) { Pingback::Secrets.new(runner: runner, env: {}, key_file: NO_KEY, token_dir: NO_KEY).fetch(:buzzsprout) }
    assert_match(/op signin/, error.message)
    assert_match(/Buzzsprout API token/, error.message)
  end

  # A read-only 1Password service account key (for SSH and scripts, where the
  # desktop app can't unlock) is handed to op when the key file exists.
  # Over SSH the desktop app can't unlock, so a token can also sit in
  # ~/.config/pingback/<name>-token (mode 600); it wins over op.
  def test_token_file_is_used_before_op
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "buzzsprout-token"), "filetok\n")
      File.chmod(0o600, File.join(dir, "buzzsprout-token"))
      runner = ->(*) { flunk "op should not run" }
      assert_equal "filetok", Pingback::Secrets.new(runner: runner, env: {}, key_file: NO_KEY, token_dir: dir).fetch(:buzzsprout)
    end
  end

  def test_token_file_readable_by_others_is_refused
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "buzzsprout-token"), "filetok")
      File.chmod(0o644, File.join(dir, "buzzsprout-token"))
      error = assert_raises(Pingback::Secrets::Error) do
        Pingback::Secrets.new(runner: ->(*) { flunk }, env: {}, key_file: NO_KEY, token_dir: dir).fetch(:buzzsprout)
      end
      assert_match(/chmod 600/, error.message)
    end
  end

  def test_service_account_key_file_is_passed_to_op
    Dir.mktmpdir do |dir|
      key = File.join(dir, "op-service-account-token")
      File.write(key, "ops_abc\n")
      File.chmod(0o600, key)
      calls = []
      runner = ->(*cmd) { calls << cmd; ["s3cret\n", true] }
      assert_equal "s3cret", Pingback::Secrets.new(runner: runner, env: {}, key_file: key, token_dir: NO_KEY).fetch(:buzzsprout)
      assert_equal [[{ "OP_SERVICE_ACCOUNT_TOKEN" => "ops_abc" }, "op", "read",
                     "op://Pingback Podcast/Descript/Buzzsprout API token"]], calls
    end
  end

  # YouTube: the Pingback Podcast Google account's OAuth client and refresh
  # token, on a "YouTube" item in the same vault.
  # The pipeline talks to Buzzsprout and YouTube only.
  def test_only_buzzsprout_and_youtube_keys
    assert_equal %i[buzzsprout youtube_client_id youtube_client_secret youtube_refresh], Pingback::Secrets::ITEMS.keys
  end

  def test_youtube_keys_live_on_a_youtube_item
    calls = []
    runner = ->(*cmd) { calls << cmd; ["v\n", true] }
    secrets = Pingback::Secrets.new(runner: runner, env: {}, key_file: NO_KEY, token_dir: NO_KEY)
    %i[youtube_client_id youtube_client_secret youtube_refresh].each { |k| secrets.fetch(k) }
    assert_equal ["op://Pingback Podcast/YouTube/Client ID", "op://Pingback Podcast/YouTube/Client secret",
                  "op://Pingback Podcast/YouTube/Refresh token"], calls.map(&:last)
  end

  # Greg's 1Password is a separate account: he pastes each key once
  # (`bin/episode keys`) and it's saved where fetch looks first.
  def test_save_writes_a_private_token_file_that_fetch_reads
    Dir.mktmpdir do |dir|
      token_dir = File.join(dir, "pingback")
      secrets = Pingback::Secrets.new(runner: ->(*) { flunk "op should not run" }, env: {}, key_file: NO_KEY, token_dir: token_dir)
      path = secrets.save(:youtube_refresh, " 1//rt \n")
      assert_equal File.join(token_dir, "youtube_refresh-token"), path
      assert_equal 0o600, File.stat(path).mode & 0o777
      assert_equal 0o700, File.stat(token_dir).mode & 0o777
      assert_equal "1//rt", secrets.fetch(:youtube_refresh)
    end
  end

  def test_saved_lists_which_keys_are_on_this_machine
    Dir.mktmpdir do |dir|
      secrets = Pingback::Secrets.new(runner: ->(*) { flunk }, env: {}, key_file: NO_KEY, token_dir: dir)
      secrets.save(:buzzsprout, "b")
      assert secrets.saved?(:buzzsprout)
      refute secrets.saved?(:youtube_refresh)
    end
  end

  def test_service_account_key_file_readable_by_others_is_refused
    Dir.mktmpdir do |dir|
      key = File.join(dir, "op-service-account-token")
      File.write(key, "ops_abc")
      File.chmod(0o644, key)
      runner = ->(*) { flunk "op should not run" }
      error = assert_raises(Pingback::Secrets::Error) do
        Pingback::Secrets.new(runner: runner, env: {}, key_file: key, token_dir: NO_KEY).fetch(:buzzsprout)
      end
      assert_match(/chmod 600/, error.message)
    end
  end
end
