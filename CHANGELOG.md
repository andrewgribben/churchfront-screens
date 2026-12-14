# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Bible versions beyond the built-in KJV. Bible > Versions, Import a file adds a Bible the church has (the app's own
  format, or whole-Bible JSON keyed book, chapter and verse), for versions under copyright the church has permission
  to show. Versions are kept in the library's Bibles folder, so app updates leave them alone, and can be removed
  there. A file is checked as a whole Bible before it is kept, so a cut-off one leaves nothing behind. A version's
  copyright line (filled in for NIV, ESV, NLT and others on import, editable under Credit) is shown small at the foot
  of its slides.
- Parallel scripture: the Bible panel picks the version and, with Side by side, up to four versions shown together.
  Each slide holds the same whole verses in every version, a column each with its abbreviation above and the
  reference below ("John 3:16 (KJV / WEB)"); a verse too long for a column is cut into the same number of pieces in
  each. The columns follow the theme's text box and type. A lower third (and a look theme with a short box) shows the
  first version only, with "John 3:16 KJV", since side by side won't fit a bar; a look theme with a full-height box
  keeps the columns. A verse a version leaves out (Matthew 17:21 in most modern translations) is said so when looked
  up alone, and left out of that version's column.
- The connector's bible tool takes version or versions, lists the installed versions and removes one (the operator
  is asked). Text commands take versions too: "bible kjv/web John 3:16".

### Changed
- A picture placed on a slide shows whole, letterboxed in its box, instead of filling the box and cropping what
  spills over. New pictures start as Fit wherever they are added: Insert in the editor and the object inspector, an
  imported picture or PDF deck, the connector's place_media (which now takes scaling) and set_object (a new media
  element given no `media.adjust`). Pictures already on slides keep what they have; set `media.adjust.scaling` to
  `"fit"` (or adjust_media with placed and scaling fit) to letterbox one. The object inspector gains a Fit, Fill,
  Stretch choice for a placed picture or video.

### Fixed
- A slide that is only a picture (one placed picture, no words, no shapes) showed nothing on a screen whose look
  sets its own theme (the Projector) or a lower third (the stream): those looks keep only a slide's words. Such a
  slide is now media: going live, it plays its picture on the media layer, whole and fitted to the screen, on every
  screen whose look includes the media layer, in that layer's place (under the words), and
  leaves the slide layer and any lower third empty. A screen whose look leaves out the media layer doesn't show it.
  The next slide takes it off unless that slide brings media of its own, and Clear media takes it off. Slides with
  words, songs and Bible verses are unchanged, lower thirds included.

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
