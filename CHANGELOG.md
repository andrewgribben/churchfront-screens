# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Scheduled going live: a weekday and time to go live (Sunday 10:25), ending after a number of minutes or at a
  time, edited in Settings, Library and Backups, with a button that adds one five minutes before each service time.
  At the time the stream goes live to the saved destination, and the recording follows through Record when
  streaming. A few minutes before (Warn 2 minutes before, 1 to 15), a bar under the top bar counts down ("Going live
  in 1:45") with Cancel, which skips that one time, and Go live now; the top bar's button shows LIVE IN and the time
  left. When going live couldn't work (no ffmpeg, no stream key, no destination) the bar says why and nothing is
  tried. A stream already live at the start is left alone, and only a stream the schedule started is ended at the
  end. A scheduled stream that fails is tried three more times, 20 seconds apart, then left failed. The next
  go-live shows in By the clock and the Record tool. Stored in the show as `goLiveSchedule`; the connector reads and
  sets it (the broadcast tool's `schedule`, `schedule_from_service_times` and `warning_minutes`), and a go-live time
  Claude adds or moves needs the operator's yes.
- Recording and the stream as actions for slides, macros and triggers (start, stop or toggle), and a trigger's
  action can now be changed in Settings, so a MIDI note or CC can start recording. Commands `record on|off|toggle`,
  `rec`, `start recording`, `stream start|stop|toggle`, `go live` and `end stream`, so OSC `/record/on`,
  `/record/off`, `/record/toggle`, `/stream/start`, `/stream/stop` and `/stream/toggle`; `stream on|off` still
  switches Broadcast mode. Going live from the connector's live tool asks the operator, and a macro or slide action
  that goes live counts as sending off this Mac.
- Presentation API: `GET /v1/capture/start` and `/v1/capture/stop` start and stop the recording, and
  `/v1/capture/status` reports it, as the published OpenAPI document describes capture. It never touches the stream.
- One broadcast button at the left of the top bar, in every mode: GO LIVE, LIVE and the time, REC and the time,
  both together, or STREAM FAILED with the reason (ffmpeg's error put in words). A click opens one popover to go
  live, end the stream, start or stop recording, or dismiss a failure; nothing changes until it's confirmed there.
- Record when streaming (Settings, Library and Backups): going live starts a recording, and ending the stream stops
  it. A recording already running is left alone, and one the stream started keeps going if the stream fails.
- Recording quality, separate from the stream's: High (1080p, 20 Mbps), Standard (1080p, 12 Mbps, as before) or
  Small (720p, 5 Mbps). The connector's broadcast tool takes `record_with_stream`, `record_quality` and
  `record_toggle`, and its `stream_stop` after a failed stream clears the failure and stops the recording it started.
- Quitting while recording finishes the file first, and the quit question says the stream ends and the recording is
  saved.
- Settings, Audio, the Record tool and Broadcast's Stream sound choose which of the input's channels the recording
  and stream take: a stereo pair (any two channels) or one or two mono channels mixed into the middle, saved with
  the device. The connector's broadcast tool takes `audio_channels` ("13-14", "mono 3", "mono 3,4"), lists each
  input's channel count, and while streaming reports `stream_stats` and `audio_running`.
- Settings, Library and Backups: choose where recordings are saved (Movies, in the app's folder, as standard), kept
  on this Mac. A chosen folder that isn't there when recording starts (a drive unplugged, a cloud folder not
  synced) is never made again in its place: the operator is asked to try again, choose another folder or use the
  standard one, and the assistant's record_start gets an error instead.

### Changed
- The live stream is encoded in the app: the hardware H.264 encoder (VideoToolbox, no frame reordering, a key
  frame every 2 s) and AAC (48 kHz, 160 kbps), written as FLV (Adobe's FLV and F4V specification, annex E) into
  ffmpeg, which only relays it (`-c copy`, and `tee` for several destinations). Raw 1080p frames piped into ffmpeg
  (about 250 MB a second) let only about 10 distinct frames a second through. When ffmpeg falls behind, frames
  are dropped before encoding and the picture picks up again on a key frame.
- Sound for recording and streaming is read through Core Audio's HAL input unit (Apple TN2091) instead of
  AVFoundation's capture or ffmpeg's: every channel the device has, handed on as stereo. ffmpeg's own capture of
  an 18-channel USB mixer lost samples (crackle) and could stall the picture. A sound input that isn't connected
  leaves the picture going with silence, and the log says why.

### Fixed
- In a narrow window the top bar ran off both edges. The broadcast button and Settings now keep their place and only
  the middle gives way: the layer clears drop their labels, then fold into one menu.
- ffmpeg stopping while frames were still being sent to it (a failed stream, a lost server) could end the whole
  app with SIGPIPE. The app now ignores SIGPIPE and the stream's pipe reports the error instead, so the stream
  shows as failed and everything else keeps running.
- Ending a stream could leave ffmpeg running and still sending: the sound input never ends by itself, and the
  stop waited behind a write that ffmpeg was no longer reading. ffmpeg now gets `-shortest`, the app's pipe ends are
  close-on-exec, and stopping sends SIGTERM after 3 s and SIGKILL after 6 s without waiting on the write queue.
- An old stream's ffmpeg exiting late could stop the stream that replaced it. Each stream has a number, and only
  the one running now can fail.
- A server that stops taking the stream (a half-closed connection) left the stream showing as live while nothing
  went out. After 20 s with nothing taken, the stream fails with that reason; the connector's status shows it as
  `stream_failed`.
- The destination is kept on this Mac, and Broadcast mode's destination list starts from it instead of YouTube
  (Custom RTMP when a custom address is set). The connector's `destination` sets both, and an unknown name is an
  error.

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
