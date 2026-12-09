# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Song search in the New Song sheet: type a title (and artist) to find the words on LRCLIB (lrclib.net, a free open
  lyrics database with a documented API), pick a match, and the app lays the song out: sections found from the
  words (Verse 1, Chorus, Pre-Chorus, Bridge, Tag), two to four short lines a slide split evenly, no end
  punctuation, and an arrangement when a section repeats. Lyrics pasted from anywhere get the same treatment, with
  a preview and a lines-per-slide choice before the song is made. A song already in the library is offered instead
  of a copy. The church projects the words under its own CCLI licence.
- The New Song sheet opens on search: one box for title and artist (Return runs it), results with title, artist
  and the first lines, songs already in the library above them, and a visible searching state and message when
  nothing is found or the search fails. Picking a result, Paste lyrics or Type it in moves on to checking the
  slides. File > Search for a Song (Shift-Command-N) and the library's new song button open it; File > New Song
  from Lyrics opens straight on pasting.
- `CUESCREENS_BRIDGE_FILE=<path>` on the app and on `cuescreens-mcp`: a test copy serves the Claude connector
  through its own bridge file, leaving the installed app's connector alone.
- Assistant and connector: `search_lyrics`, and `lyrics_match` / `lyrics` / `lines_per_slide` / `duplicate` on
  `create_presentation`. Claude sees each match's first line and planned sections, never the whole lyric.

### Changed
- CLAUDE.md: song search may fetch lyrics from public web sources with documented APIs; open-source code may be
  read for its approach with attribution, never copied (this app is Apache-2.0).

## 0.2.0 - 2026-12-01

### Added
- MIDI note map: notes select playlists and items, fire slides, clear layers and run macros.
- Presentation API: answers the requests documented for ProPresenter's network API on a port of its own, so
  playback and show apps built for that API can drive the app.
- Follow ProPresenter: shows the slide ProPresenter has live, read through its published API.
- `Tools/dev/run_selftests.sh`, contributor docs and a CI build.

### Changed
- Self-tests are compiled into debug builds only.
- The app's folders and NDI outputs use its name: a new library goes in Documents/Churchfront Screens, recordings in
  Movies/Churchfront Screens, and NDI outputs appear as "Churchfront Screens <name>". A Mac with an existing
  CueScreens folder keeps using it, so no library or recording moves. NDI receivers set up for "CueScreens <name>"
  need to pick the new source name once.
- NDI loads only the shared NDI runtime (installed from ndi.video; it comes with the free NDI SDK for Apple), not
  copies inside NDI's own apps. A Mac with only NDI Tools needs the runtime installed once. Screen Setup links to
  ndi.video next to the NDI output.
- The Chord Charts folder is the folder last picked a chart from, or Documents/Chord Charts, instead of a fixed
  company folder.
- The packaged app and the Claude connector include LICENSE and NOTICE; Settings, About opens them. NOTICE gives the
  KJV text's source and says it isn't public domain in the United Kingdom.
- CI runs the main self-test suite on every pull request.
- Release builds no longer carry the path of the folder they were built in.

### Security
- The new integrations are off in a new library, reach other computers only through Setup > Network, and can't be
  switched on by the Claude connector.
- The web remote keeps its password for the open tab only, not in the browser for good, and an address that gets the
  password wrong five times in a minute is refused for a minute.
- Churchfront Sync over UDP carries only playback position (song, section, transport). Cue and command messages,
  which act on the screens, need a TCP connection, since a UDP sender's address can be faked.
- Apps found on the network by Bonjour (Churchfront Sync playback apps, Churchfront Tracks show feeds) are judged by
  the address they reach, against Setup > Network, before anything they send is acted on or they get slide text.
  Apps on this Mac always pass, whether Bonjour finds them on loopback or the Mac's own network address.
- Changing Setup > Network closes open connections the new setting no longer allows (control ports, Sync and
  Churchfront Tracks).
- Network commands are refused when what they do would put another app's window or a camera on screen, however
  they're worded ("go to camera", a media bin item, a canvas command). Macros and text mappings set up here still can.
- Every connector tool that reads a file back to Claude (import, chord charts, audio timing, documents) asks first
  for a path outside the usual document folders.
- A macro or slide action Claude adds that sends RossTalk asks first, like HTTP, TCP, UDP and OSC. Every action type
  now says whether it sends off this Mac, so a new one can't be missed.
- The Churchfront Tracks address set by hand is the operator's setting; Claude can set it only with a yes.
- Sync, Churchfront Tracks and connector messages have a size limit, and Sync takes at most 32 connections.
- The web remote's password is kept in the keychain (moved from the app's preferences on first launch).
- Release builds ignore the Planning Center test settings (`CUESCREENS_PCO_BASE`, `CUESCREENS_PCO_TOKEN`), so
  Planning Center credentials only ever go to Planning Center.

## 0.1.0

- First public release.
