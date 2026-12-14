# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- A Video input layer at the bottom of the stack (video input, media, slide, announcements, overlays, messages)
  for a live camera, NDI source or window. Anything on the media layer (a slide's background, a video, the logo)
  covers it, and it shows through again when the media layer is cleared, with the media layer's fades. Clear All
  and Clear to logo leave it running, so the stream's camera stays up through a clear; the setting "Clear All
  clears this layer" (Settings, Looks, and the look inspector in Edit mode) is off by default. Under Clear to
  logo the camera keeps running behind the logo and shows when the logo is cleared. The layer has its own Clear
  button (Input) in the clear panel and Video input in the clear bar, and on the web remote.
- Looks choose per screen whether the video input shows (a Video input column, and `video` in set_look's layers),
  so the stream can show the camera while the projector doesn't. Looks saved before this show the video input
  wherever they showed media, which is where a camera used to play; untick it for screens that shouldn't show
  the camera. A song on a words-only key leaves the video input out with the media.
- Commands: `camera [name]` and `ndi [source]` put the source on the video input layer; add `on media` to use the
  media layer as before. `window <app>` stays on the media layer (`on input` moves it). `clear input` (also
  `clear video input`, `clear camera`) clears the layer; `clear video` still clears the media layer. The
  presentation API's `clear/layer/video_input` now clears the video input layer. A new action, Video input, puts
  a camera or source on the layer from a macro or slide.
- Clicking a camera or NDI source in the media bin's Cameras and inputs puts it on the video input layer; its menu
  has Play on the media layer. A camera on both layers, or on a stage tile, still runs one shared capture.
- Assistant and connector: get_now and get_show's live state show the video input's source, kind and the screens
  showing it; get_show's screens list each screen's layers; the `clearAllClearsVideoInput` setting; updated
  live, set_look and set_screen descriptions. The screens engine mirrors the layer.
- Stage designs and Stage NDI outputs support portrait 1080 × 1920 at 30 fps. Convert an existing design
  with its Canvas picker, then select the matching NDI format in Settings, Video Outputs.
- Camera formats: each camera runs at the best it offers up to 1080p60 (largest size up to 1920 by 1080, then the
  fastest rate up to 60), set on the device's format and frame duration. Settings, Video Inputs (and Setup, Video in)
  picks another size and rate per camera, kept on this Mac. Capture used to ask for a 1080p preset and leave the
  rate to the camera, which ran USB webcams at 30.
- Camera tiles in stage layouts: a Camera item shows a chosen camera live, so a Multiview can show cameras beside
  the screens. On NDI and DeckLink stage outputs the camera's frames are laid in every frame under a hole in the
  drawn picture. Also in get_object and set_object (cameraID).

### Changed
- Each camera has one capture session, shared by everything that shows it (the media layer, canvases, object
  fills), and several cameras run at once. A camera a canvas plays on its own (the stream's input) now runs.
- Two cameras with the same name are numbered ("USB Video", "USB Video 2").
- A multiview's screen tile on NDI (or DeckLink) didn't show what that screen sends: the camera on the video input
  layer was missing under the words, so remote operators couldn't tell which camera was live. Video on the media
  layer, a screen's canvas slice, placed videos and live props were left out or wrong the same way, because the
  output drew the tile's screen as words and pictures only, once a second. Each screen tile is now that screen's
  own compositor, the one its outputs use, laid in frame by frame, so the tile matches the stream exactly. Items
  placed over a tile (a label, a clock) still draw over it. Screens nest as on the displays: never a tile of its own
  screen, and at most two deep.
- Media with see-through parts (a logo PNG on a transparent background, a solid colour with alpha, a picture fitted
  with bars) no longer hides the video input: the camera or NDI source shows through the transparent parts, on the
  screens, the Outputs previews and the Blackmagic and NDI outputs, and get_now's `video_input.showing_on` lists
  those screens. Solid media (photos, JPGs, videos) still covers it. A logo fading in or out over the camera
  fades just the logo; the camera stays whole underneath.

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
