# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Presentation API: the status stream, `POST /v1/status/updates`, so Bitfocus Companion's "ProPresenter API" module
  connects and shows live feedback (it looped on "unknown_error" and reconnected every two seconds, since the
  request answered 404). The body names the endpoints to follow; the answer stays open as a chunked response that
  sends each one's current value as `{"url": ..., "data": ...}` followed by a blank line, then again whenever it
  changes, with `timer/system_time` every second. Endpoints this app doesn't answer are left out and the stream
  carries on. A client that goes away, stops reading, or is no longer allowed by Setup > Network is closed and
  forgotten; other computers still need to be allowed there before the stream opens. Built from ProPresenter's
  published OpenAPI document and what Companion's MIT-licensed module and its npm client read
  (github.com/bitfocus/companion-module-renewedvision-propresenter-api).
- Presentation API reads and actions a controller uses: timers and their current times, props, messages, the
  stage message (read, set, hide), stage layouts and the stage screen map, layer status, audience screens (read,
  and set the Outputs switch), playlist active, focused and by id, slide indexes, the transport layers' current
  media and time, the system time, video countdown, capture status (always inactive), clear groups, and empty
  lists for global groups and video inputs. New actions: prop trigger and clear, message trigger (with token
  values) and clear, timer start, stop and reset (one or all), stage screen layout, next and previous within the
  active, focused or a named presentation, playlist focus and item triggers, library cue triggers, and media and
  audio play and pause. Still not answered (404): timelines, captures, media and audio playlists by id,
  announcement-layer triggers, timer edits and increments, seeking, video input triggers and "find my mouse".
  This answers `/v1/presentation/slide_index`, so control systems can follow the live slide.

### Fixed
- Presentation API: `GET /v1/presentation/focused` answers the focused presentation's id (uuid, name, index),
  as documented, instead of the whole presentation; `presentation/active` includes each group's and slide's uuid.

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
