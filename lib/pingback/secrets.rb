# frozen_string_literal: true

require "open3"
require "fileutils"

module Pingback
  # API tokens come from 1Password at run time (never stored on disk): vault
  # "Pingback Podcast", item "Descript", field "Buzzsprout API token".
  # PINGBACK_<NAME>_TOKEN overrides (e.g. PINGBACK_BUZZSPROUT_TOKEN).
  #
  # YouTube: the OAuth client and refresh token of the Pingback Podcast
  # Google account, item "YouTube" (fields "Client ID", "Client secret",
  # "Refresh token").
  #
  # A host whose 1Password account can't see the vault (Greg) pastes each key
  # once with `bin/episode keys`; #save puts it in TOKEN_DIR/<name>-token.
  #
  # Over SSH (or anywhere the desktop app is locked): a token saved in
  # TOKEN_DIR/<name>-token (mode 600) is used before op, and op reads with a
  # read-only service account key from KEY_FILE (mode 600) when that exists.
  class Secrets
    class Error < StandardError; end

    VAULT = "Pingback Podcast"
    ITEMS = {
      buzzsprout: ["Descript", "Buzzsprout API token"],
      youtube_client_id: ["YouTube", "Client ID"],
      youtube_client_secret: ["YouTube", "Client secret"],
      youtube_refresh: ["YouTube", "Refresh token"]
    }.freeze
    TOKEN_DIR = File.expand_path("~/.config/pingback")
    KEY_FILE = File.join(TOKEN_DIR, "op-service-account-token")

    def initialize(runner: ->(*cmd) { out, status = Open3.capture2(*cmd); [out, status.success?] }, env: ENV,
                   key_file: KEY_FILE, token_dir: TOKEN_DIR)
      @runner, @env, @key_file, @token_dir = runner, env, key_file, token_dir
    end

    def fetch(name)
      item, field = ITEMS.fetch(name)
      from_env = @env["PINGBACK_#{name.to_s.upcase}_TOKEN"]
      return from_env unless from_env.to_s.empty?

      from_file = private_file(token_file(name))
      return from_file unless from_file.to_s.empty?

      out, ok = @runner.call(*service_account, "op", "read", "op://#{VAULT}/#{item}/#{field}")
      token = out.to_s.strip
      return token if ok && !token.empty?

      raise Error, "Couldn't read the #{field} from 1Password (vault \"#{VAULT}\", item \"#{item}\", " \
                   "field \"#{field}\"). Run `op signin` and check the item exists " \
                   "(over SSH, save the token in #{TOKEN_DIR}/#{name}-token, mode 600)."
    end

    # Saves a key to TOKEN_DIR/<name>-token (dir 700, file 600).
    def save(name, value)
      ITEMS.fetch(name)
      FileUtils.mkdir_p(@token_dir)
      File.chmod(0o700, @token_dir)
      path = token_file(name)
      File.open(path, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write("#{value.strip}\n") }
      File.chmod(0o600, path)
      path
    end

    def saved?(name) = File.file?(token_file(name))

    def field_name(name) = ITEMS.fetch(name).last

    private

    def token_file(name) = File.join(@token_dir, "#{name}-token")

    # [{ "OP_SERVICE_ACCOUNT_TOKEN" => key }] when the key file is there.
    def service_account
      key = private_file(@key_file)
      key.to_s.empty? ? [] : [{ "OP_SERVICE_ACCOUNT_TOKEN" => key }]
    end

    # A secret's contents, or nil when the file isn't there.
    def private_file(path)
      return unless path && File.file?(path)
      raise Error, "#{path} can be read by other users; run `chmod 600 #{path}`" if File.stat(path).mode.anybits?(0o077)

      File.read(path).strip
    end
  end
end
