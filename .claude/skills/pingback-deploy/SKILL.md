---
name: pingback-deploy
description: Take a Pingback Podcast episode from an unlisted YouTube video and a private Buzzsprout episode (both exported from Descript) to scheduled on Buzzsprout, YouTube and pingbackpodcast.com. Use when Joel or Greg runs `pingback-deploy`, says "/pingback-deploy [N]", "new episode", "episode N is ready", or asks to add, sync, ship or publish an episode.
---

# /pingback-deploy [N]

Started by the `pingback-deploy` terminal command (`bin/pingback-deploy`), or
typed in Claude Code. Joel or Greg may be running it.

**The host's only job before starting:** export the finished episode from
Descript to
- **YouTube, Unlisted** (not Private), and
- **Buzzsprout, private**, with "Episode N" in the title.

No description, chapters, thumbnail or scheduling: the pipeline does those.
It works only from YouTube and Buzzsprout; it never talks to Descript.

**What you do: everything else.** One episode file
(`_posts/YYYY-MM-DD-episode-N.md`) is the source of truth. You draft it from
the transcript (title, description, chapters, show notes, moments, thumbnail
headline); the host reviews the preview; on **"ship it"** the scripts set
Buzzsprout and YouTube from it and schedule all three for the **release slot:
Monday 09:00 Azores time** (`release:` in `_config.yml`).

**Never run `sync`, `publish`, `ship`, `git push`, or anything that makes
something public, without the host's explicit word in this conversation**
("ship it", "go", "schedule it"). Drafting, local files, local commits, the
preview server and read-only API calls are fine. Episodes 1–3 are locked (`buzzsprout_locked_through`); never
try to change them.

## 0. Intake: ask once, up front
Work out the episode number: N if given, else one more than the highest
`episode:` in `_posts/`. Then ask everything in **one** go (AskUserQuestion for
the choices, plain questions for the rest):

1. **Episode number**: confirm the one you worked out.
2. **YouTube link** (Unlisted). Check the Buzzsprout export is done (private,
   "Episode N" in its title); `new` finds it by that.
3. **Guests**: full names, links (site, X, GitHub, company). Or just Joel and Greg.
4. **Release time**: default is the next release slot (Monday 09:00 Azores,
   which is UTC-1 in winter and UTC+0 in summer). Offer that, the Monday
   after, and "other". Write `date:` in Pacific with that day's offset (e.g.
   `2026-11-02 02:00:00 -0800`).
5. Anything to mention in the notes (links, sponsors, corrections).

Don't ask for what you can read (duration, ids, speakers).

## 1. Scaffold and transcript
```bash
bin/episode new N --youtube <video link>
    # post from the video (duration, youtube_id); links the private
    # Buzzsprout episode with "Episode N" in its title
bin/episode transcript N --wait   # Buzzsprout's transcript; waits up to 20 min
                                  # while Buzzsprout processes a fresh upload
```
If `new` says the video is private, ask the host to set it to Unlisted in
Studio and Save. If it couldn't find the Buzzsprout episode, ask the host to
export it (or fix its title), then `bin/episode link N`. If someone comes out
as "Speaker 03" in the transcript, add `speaker_names:` and run `transcript`
again. If it times out, carry on drafting what you can and try again.

## 2. Draft (you write; read the whole transcript first)
Fill every TODO. House rules:
- **title**: sentence case, specific, no clickbait ("Sam Ruby on Roundhouse, Rails as a 4GL, and …"). Also the YouTube title.
- **description**: one or two plain sentences. Used on cards, SEO and the share card.
- **date**: the release time from intake, `YYYY-MM-DD HH:MM:SS -0800`/`-0700`;
  rename the file so its date matches. A future date **schedules** the page:
  Jekyll leaves it out of every build, and the release timer (started by the
  push) deploys it at that time.
- **topics**: slugs from `_data/topics.yml` only (rails, ai, indie, tools, other-tech).
- **guests**, **speaker_names** as needed.
- **chapters**: you write them from the transcript: where the conversation
  really turns to a new subject, 6–15 for a typical hour, short plain titles.
  YouTube's rules: first at `0:00`, at least 3, each ≥10 s apart (`bin/ci`
  and `sync` refuse otherwise). Times come from the transcript turns.
- **show notes** (the body): 2–4 short paragraphs of what's discussed, then
  `## Find <guest>` with their links. Fact-check names, titles and links; fix
  transcription slips ("Roudhouse" → Roundhouse, "white coded" → vibe coded).
- **moments**: 6–10, each `{ t, title, quote, topics }`. Real words, lightly
  tidied (drop "uh", false starts), never invented. Times match the transcript.
- **thumbnail_text**: 2–5 words for the thumbnail headline (the guest's name,
  or the episode's main subject). Optional **thumbnail_frame: "m:ss"**: a
  moment where both faces look good on video; without it the cover art is used.
- Plain writing: no AI-sounding filler, no all-caps, no em-dash-heavy prose.

Then:
```bash
bin/episode thumbnail N   # renders assets/images/episodes/episode-N.jpg; look at it
bin/og-cards N            # the Claude hook usually does this after edits
bin/ci                    # must say "CI passed."; lists scheduled posts
bundle exec jekyll serve --port 4100 --future   # http://localhost:4100/episodes/episode-N/
bin/episode sync N --dry-run   # what will change on Buzzsprout and YouTube
```
Commit locally (no push). Report: preview URL, title, the chapters, the
thumbnail (path), anything you weren't sure about (names, links, dates).
Edit until the host says **"ship it"**.

## 3. Ship (only on the host's "ship it")
```bash
bin/episode ship N
```
It stops at the first failure and runs, in order: committed + `bin/ci` →
`sync` (Buzzsprout: title, notes, tags, number, chapters; YouTube: title,
description with chapters, thumbnail) → `publish` (Buzzsprout and YouTube
scheduled for the post's date; both stay private until then) → `git push`
(arms the release timer) → shows the timer run.

Then `bin/episode check N` must be all ✓ (the custom thumbnail stays "?";
it was uploaded by `sync`). Report the links and commit hash. After release,
check the live page; if it isn't live a few minutes after release, run
`gh workflow run jekyll.yml` and find out why the timer missed.

`--paste` on sync/publish/ship skips the YouTube API: the description goes to
the clipboard and the host pastes it, uploads the thumbnail and schedules in
Studio. Use it only if the API is down.

## If something fails
Stop and say what failed in plain words; don't half-publish.
- Keys: read from `~/.config/pingback/<name>-token` first, then 1Password
  (vault "Pingback Podcast": item "Descript" field "Buzzsprout API token",
  item "YouTube" for Client ID, Client secret, Refresh token). A host whose
  1Password can't see that vault (Greg uses his own account) runs
  `bin/episode keys` once and pastes each from the items Joel shared with him.
  Ask the host to run it themselves (`! bin/episode keys`); never ask them to
  paste a key into the chat.
- YouTube "sign in again": the refresh token was revoked; someone runs
  `bin/episode youtube-login` as the Pingback Podcast Google account and
  shares the new token the same way.
