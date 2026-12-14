# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Stage designs and Stage NDI outputs support portrait 1080 × 1920 at 30 fps. Convert an existing design
  with its Canvas picker, then select the matching NDI format in Settings, Video Outputs.
- Camera formats: each camera runs at the best it offers up to 1080p60 (largest size up to 1920 by 1080, then the
  fastest rate up to 60), set on the device's format and frame duration. Settings, Video Inputs (and Setup, Video in)
  picks another size and rate per camera, kept on this Mac. Capture used to ask for a 1080p preset and leave the
  rate to the camera, which ran USB webcams at 30.
- Camera tiles in stage layouts: a Camera item shows a chosen camera live, so a Multiview can show cameras beside
  the screens. On NDI and DeckLink stage outputs the camera's frames are laid in every frame under a hole in the
  drawn picture. Also in get_object and set_object (cameraID).
- A prop can show a live camera, NDI source or app window: a picture-in-picture over the stream. A media element
  whose media is a camera, NDI source or window plays live in its box on screens, the main window's previews and
  the video outputs (NDI and Blackmagic frames), through the same feeds object fills use, so a camera already on
  the media layer is not opened twice. Thumbnails and editors show a labelled stand-in. Make one from Make
  Prop on an item in "Cameras and inputs" (or a drop on the Overlays panel), from the Media menu's new "Cameras
  and inputs" section in the prop and slide object editors, or with make_prop (`camera USB Video 2`, `ndi ...`,
  `window ...`, or a bin item). A prop made from a live source is 640x360 in the bottom-right corner, 48 px in,
  with 16 px rounded corners and a 3 px white border; make_prop takes an optional `box` to place it elsewhere.
  Placed media's border is now drawn over the media rather than under it, so it shows; the object inspector has
  a Border control for pictures, videos and live sources.
- Make Prop: any picture or video in the media browser (the media bin, a collection or a folder) becomes an overlay
  in one step, from its menu or by dropping it on the Overlays panel's drop zone (into the collection shown). The prop
  is named after the file and holds one media element: a 16:9 file, or one larger than the 1920x1080 canvas, fills
  the canvas fitted to its own shape; a smaller one keeps its own pixel size, centred. Pictures keep their
  transparency; videos are muted and loop. It is then an ordinary prop, moved and sized in Settings > Overlays and
  toggled from the Overlays panel.
- Assistant and connector: make_prop does the same from a media bin item or a file path, optionally into a prop
  collection. It makes the prop without showing it.

### Changed
- Each camera has one capture session, shared by everything that shows it (the media layer, canvases, object
  fills), and several cameras run at once. A camera a canvas plays on its own (the stream's input) now runs.
- Two cameras with the same name are numbered ("USB Video", "USB Video 2").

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
