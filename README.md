# Pingback Podcast

The website for the [Pingback Podcast](https://pingbackpodcast.com), plus the scripts that publish each episode to YouTube, Buzzsprout and the site. Hosted by Joel Gaff Jr. and Greg Molnar.

It's a Jekyll site on GitHub Pages. A push to `main` deploys it.

## Publishing an episode

There are two steps for the host, and the pipeline does everything else.

1. **Export from Descript twice:**
   - to **YouTube** as **Unlisted**;
   - to **Buzzsprout** as **private**, with `Episode N` in the title (for example "Episode 10 - Whatever").

   Don't add a description, chapters or a thumbnail, and don't schedule anything.
2. **Run `pingback-deploy`** in any terminal. You can add the episode number (`pingback-deploy 10`), or type `/pingback-deploy 10` inside Claude Code.

Claude asks for the YouTube link, any guests and the release time, which defaults to the next **Monday 09:00 Azores time**. Then it:

- makes the episode post from the video and finds the Buzzsprout episode;
- pulls Buzzsprout's transcript, waiting while Buzzsprout processes the audio;
- writes the title, description, chapters, show notes, best moments and thumbnail headline from the transcript;
- renders the YouTube thumbnail and the share card, runs the checks, and shows you a preview at http://localhost:4100.

Read the preview and ask for any changes. Nothing goes public until you say **"ship it"**. Then `bin/episode ship N` does this, stopping at the first problem:

1. runs the checks (`bin/ci`);
2. updates Buzzsprout (title, notes, tags, episode number, chapters) and YouTube (title, description with chapters, thumbnail);
3. schedules Buzzsprout and YouTube for the release time;
4. pushes the site. A release timer on GitHub publishes the episode page at the same moment.

`bin/episode check N` shows the whole release as a checklist.

## Setting up a computer

You need Linux or macOS, the Ruby version in `.ruby-version` (for example `mise install ruby@3.4.13`, then make sure `ruby -v` in the repo shows it), Claude Code, and push access to this repo.

```bash
git clone git@github.com:pingbackpodcast/pingbackpodcast.git ~/Work/pingbackpodcast
cd ~/Work/pingbackpodcast
bin/setup           # gems, pre-push check, `pingback-deploy` command, tool check
bin/episode keys    # paste the API keys once (see below)
```

`bin/setup` lists any missing tools. You need `yt-dlp`, `ffmpeg`, ImageMagick (`magick`), Chromium, `gh`, `claude`, and `wl-copy` or `xclip`.

### Keys

The scripts need four keys. They are in the **Pingback Podcast** 1Password vault:

| Key | 1Password item | Field |
|---|---|---|
| Buzzsprout API token | Descript | Buzzsprout API token |
| YouTube client ID | YouTube | Client ID |
| YouTube client secret | YouTube | Client secret |
| YouTube refresh token | YouTube | Refresh token |

If your 1Password can see that vault, the scripts read the keys from it automatically. If it can't (for example, you use a separate 1Password account and Joel shared the items with you), run `bin/episode keys` once. It asks for each key with hidden input and saves them in `~/.config/pingback/`, readable only by you.

The YouTube keys belong to the Pingback Podcast Google account. If YouTube ever says to sign in again, someone runs `bin/episode youtube-login`, signs in as that account, and puts the new refresh token in 1Password.

## Working on the site

```bash
bundle exec jekyll serve   # http://localhost:4000
bin/test                   # the test suite
bin/ci                     # everything the pre-push check runs
```

Tests come first: write a failing test, then the code that makes it pass. The pre-push hook runs `bin/ci` and blocks the push if anything fails.

`CLAUDE.md` describes how the site, the episode data and the publishing pipeline fit together in detail.
