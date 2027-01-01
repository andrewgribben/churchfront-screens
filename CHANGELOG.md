# Changelog

All notable changes to Churchfront Screens are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Unreleased

### Added
- Text Ask Claude (Settings > Texts; this fork only). Approved people text this Mac's Messages account and Claude
  prepares what they ask, with the church instructions, without an operator typing it in. Off until switched on.
  The page has the switch, the account being watched, what macOS has allowed (reading Messages needs Full Disk
  Access; replying needs Automation for Messages), the approved people (name plus a phone number or Apple ID email;
  07... and +44... are the same number) and an activity list. The Messages database is opened read-only and only new
  rows are read, starting from the moment it is switched on; the place is kept, so a relaunch neither repeats nor
  misses a message. Only one person's own iMessage to the watched account is answered: group chats, tapbacks, edits,
  SMS and this account's own messages are ignored. A sender who isn't on the list never reaches Claude and gets no
  reply; the log keeps only that a message was blocked and from whom. Messages sent close together are one request,
  requests run one at a time, and a short conversation is kept per sender so an answer to a question makes sense.
  Claude replies by iMessage with what changed, a question when a date, time or place is missing, or plainly that
  something failed or was refused.
  Limits are enforced in code (TextScope), not by the prompt: a text gets only the tools that read the library and
  prepare presentations and playlists, with no confirm step to say yes to; every call is checked again afterwards
  against the library as it was, and put back if it changed a setting, a macro, the church instructions, anything
  on screen, deleted anything, or gave a slide an action other than one of the church's Lights macros. Nothing
  live, streamed, recorded, sent to another device or deleted can be reached. While a service is on (streaming,
  recording, or a slide on screen) texts wait and the sender is told once. The approved list and the log are kept
  on this Mac outside the library, where no tool can reach them.
  Every request is logged against the person who asked, with exactly what it added or changed, and can be undone
  by itself from the page at any time, after other requests or a relaunch. Anything edited by hand since, or on
  screen now, is left as it is and named.
  Pictures sent by text become slides in the next service, shown whole, in the order sent (HEIC is converted to
  JPEG); a PDF is read. A YouTube link is downloaded through MeTube and added once the file is complete, in the
  church's shape; a playlist link adds every video in order and says which failed; a long playlist, or a link
  with both a video and a playlist, is asked about first. Only YouTube links are downloaded. A failed or partial
  download adds nothing, a download finishing during a service waits for it to end, and undoing leaves the file
  on disk. A test copy never reads the real Messages database and never sends. Debug builds add the TEXTS suite
  (also in BUGFIX), a screenshots suite and `Tools/dev/texts_fake_db.py`.
- `service_media`: one tool call puts pictures and videos into a service as slides at a named place. `metube`
  takes the same `after`/`before`, `lead_in` and `closing`, so a video goes in with its lights-down slide, cue,
  loop off and closing slide in one call.
- Settings > Connections: Church instructions, a box of plain text for the church's own standing rules for Claude
  (how it splits song slides, its section colours, its lighting cues and so on). It is saved in the library
  (show.json, `churchInstructions`), so it travels with the library; a show saved before it has none. Ask Claude adds
  it to its system prompt on every request, after the built-in rules and framed as the church's preferences: the
  built-in rules about the operator's yes, what is on air, going live, deleting and sending to other devices still
  win. The connector adds it the same way to the instructions the Claude app reads when it starts the connector, and
  serves it as a setting: `get_object` kind setting, id `churchInstructions` reads it, and `set_object` with
  `{value: "text"}` changes it. Because the text steers every later request, a change from Claude (the connector or
  Ask Claude, a batch included) shows the operator the new text and asks first; clearing asks too. Up to 8,000
  characters. The box has a short label and a tooltip, and Save. Debug builds add checks to ASKCLAUDE and BUGFIX
  (ChurchInstructionsSelfTest): the scripted Claude sees the text at the end of the system prompt on each request.
- Show > Cameras: drag a camera's picture to move the camera, and scroll or pinch over it to zoom. A press becomes a
  drag only once the pointer has moved 4 points, so a click (pick a person while following) and a double-click (go
  live) work as before. While dragging, the camera pans and tilts toward the pointer: right and up on the picture are
  right and up for the camera, including a camera hung upside down. The speed grows with the distance from where the
  button went down. Nothing moves within 6 points of that spot, and full speed is reached at 30% of the picture's
  width (at least 48 points). A small stick drawn from that spot to the pointer shows the drag. The camera stops when
  the button comes up, the window or app loses focus, the pointer leaves the window, the Show profile locks the tab,
  the camera stops answering, or the card goes away. Scrolling up or pinching apart zooms in. The zoom runs while the
  scroll goes on and stops a quarter of a second after it ends, or as soon as the trackpad gesture ends. A trackpad
  gesture or mouse wheel that started on the column keeps scrolling the column when a picture passes under the
  pointer. Requests are throttled: a new speed is sent only when it changes by a step of 0.05, at most every 0.1 s.
  Dragging or zooming ends Follow a person on that camera, like any move by hand. On air is allowed (operator moves are
  never held). Practice writes the move to the log and sends nothing. A locked or not-answering camera ignores the
  picture (no cursor change, and scrolling goes to the column). Open and closed hand cursors and the tooltip
  ("Drag to move, scroll to zoom") are the only other cues; the line drawn from the mouse-down point stops growing
  at full speed. The drag stops when the card's own window or the app loses focus, not when another window does. Tried on Camera 1: pan right and left, and zoom in and out,
  each start and stop as asked. Debug builds add checks to CAMERAS (CameraPictureDriveSelfTest), SHOWCAMERAS and
  TRACKING, and CUESCREENS_PICTUREPOINTER, which sends drags and wheel ticks to a test copy's picture without taking
  the Mac's pointer (issue #127).
- Show > Cameras: double-click a camera's picture to put it on air. It runs the camera's switch macro, the same way as
  the macro's own button, its key or Companion, including the macro's transition. A camera with no switch macro does
  nothing, and the picture's tooltip says why. A right-click on the picture offers the same command (and Stop
  Following while the camera follows someone). While a camera is following someone, a click on another person in its
  picture follows that person instead and keeps the shot. The camera learns the new person afresh from that picture, as
  it does at first sight. A click on empty picture, or on a camera that isn't following anyone, does nothing (owner's
  decision). A click acts only once the Mac's double-click interval has passed, so the first click of a double-click
  never picks a person, and a triple-click runs the macro only once. The Show profile's lock is read at each click, so locking the Cameras tab stops both clicks at once. Clicks are the operator's, like the shot buttons: no slide, macro, remote or Claude can pick
  who a camera follows. On a camera hung upside down the click lands on the picture as shown, which is the picture
  Vision reads. Debug builds add checks to SHOWCAMERAS and TRACKING, CUESCREENS_SHOWCAMERACARDSHOTSTEST (the
  camera card drawn in every state) and CUESCREENS_CAMERACLICKDEMO (a pretend camera with two scripted people, left
  open to be clicked) (issue #116).
- Cameras: Upside down, in each camera's setup (Edit > Cameras, under Picture), for a camera hung upside down. Screens
  turns its picture the right way up wherever it shows it: Edit > Cameras' picture and camera cards, Show > Cameras,
  preset pictures (kept as the camera sent them and turned when shown, so pictures saved before it was switched on
  turn too), camera_snapshot, and the picture Follow a person looks at (Vision is given the
  picture turned, so the person found and the outline drawn are where they show on screen). Moves are sent as they
  are: Camera 2 already reverses its own pan and tilt, so with its picture turned the move pad, arrow keys and Follow
  a person go the way the picture looks (tried on the camera: turning them round in Screens as well sent it the wrong
  way). Nothing on the camera changes. get_cameras reports `upside_down`, and set_object kind camera may change
  `upsideDown` (owner feedback, issue #112).
- Cameras: Follow a person (auto tracking) in Show. Under each camera's presets in Show > Cameras, Close, Waist and
  Full start the camera following whoever is nearest the middle of its picture, framed shoulders up, waist up or full
  length the way a broadcast operator would (eyes near the upper third, lead room when they walk, a dead zone so it
  doesn't chase small moves, slow zooms that hold the size); pressing another size reframes them, and the person
  followed is outlined on the picture. It works from the camera's small picture (`/live/av1`) with Apple's Vision
  framework on this Mac, and turns the camera on the speed curve measured on the church's cameras, at most 25°/s
  (a fifth of the camera's full speed) and speeding up by at most 20°/s each second. The cameras can't say how far
  they are zoomed, so it works out the angle of view while following: from how the picture moves as the camera turns,
  and from how much the person grows or shrinks when it zooms; until it has measured it, it doesn't take the camera's
  own turning for the person walking, and a camera that starts hunting back and forth calms itself. Brought over from
  Churchfront Video's tracker (our fork, branch onvif/all-together, Tracker.swift and Identity.swift), without its
  stage scan, following by name or framing changes (the church's decision). Only the operator starts it, with those
  buttons, and because they did it may move the camera that is on air; no slide, macro, remote command or Claude can
  start it (`ptz follow <camera>` says so). Anything can stop it: Stop following, Stop all camera movement
  (Command-period), Cameras > Stop Following a Person, `ptz stop`, the new `ptz follow off [<camera>]`, moving or
  zooming that camera by hand, sending it to a preset or home, Claude's camera_stop, turning camera control off, and
  leaving Show mode (its Stop button lives there). Practice (Edit > Cameras) keeps it off: Close, Waist and Full
  can't start following while practising, turning practice on ends following at once and stops the camera, and no
  move from following reaches the camera or the practice log. The cameras can't say where they point, so it keeps a dead-man
  check on the picture: no new picture for 0.6 s holds the camera still and 3 s ends following; a picture that stops
  changing while the camera pans, tilts or zooms ends it; out of sight for 0.3 s holds it still; no one found in 4 s,
  or out of sight for 30 s, ends it. Vision reads the decoded picture directly on a lower-priority queue (no
  conversion on the main thread), and works out what people look like only every third picture; on this Mac (M4)
  following one camera's 720p picture costs about 4% of one core. The card says what it is doing and why it stopped. Claude gets
  camera_tracking: read what each camera is doing (status) and stop it (stop), never start or reframe it; get_cameras
  reports it too. Practice mode will block it once practice mode is in. Tuning on the real cameras with someone on
  stage is still to do. Debug builds add the TRACKING suite (also in BUGFIX, with a scripted person in a pretend world
  in place of Vision), CUESCREENS_TRACKINGSHOTSTEST screenshots and CUESCREENS_TRACKINGCPUTEST, which measures what
  following costs this Mac.
- Cameras: a Cameras tab in Show's right column, beside Messages, Timers, Props and Macros, there only while camera
  control is on (mockup 04). Each camera has its small live picture, its state in plain words ("Going to Piano", "At
  Piano · on air in 2 s", "Not answering: check its address…") and its presets as buttons, the one Screens last sent
  it to marked. A camera that is on air carries the red On air tag and a red ring round its picture, and its presets
  still work (the church's decision). Stop all camera movement sits at the foot of the tab and is also Command-period
  and Cameras > Stop All Camera Movement: every camera stops, a preset on its way stops short, a switch waiting for a
  camera is dropped, and Follow a person ends too; it works whatever the Show profile locks. The tab
  drags like the others, opens with `show cameras` (also `show ptz`), and the Show profile can lock it (never hide it);
  moving by hand, saving presets and camera setup stay in Edit, Cameras. A new Cameras menu holds the tab and Stop
  all; with camera control off it offers only to turn it on, and Command-period stays free. Command-period still
  cancels typing in a text box (and stops the cameras too); while Ask Claude is working it stops Claude and every
  camera, and a click on Ask Claude's Stop stops only Claude. Claude's camera_stop with no camera now also drops a
  waiting switch. Fixed: a stop sent after a preset recall or Home now reaches the camera (the link had thought it was
  still); a stop drops recalls still waiting their turn, and is sent again after a recall the camera was still taking,
  so nothing moves after it and the tab never says the camera got there; a recall right after letting go of a move by
  hand is no longer cut short by the let-go's second stop. Debug builds add the SHOWCAMERAS suite (also in BUGFIX) and
  CUESCREENS_SHOWCAMERASSHOTSTEST screenshots.
- Cameras: practice mode. A switch in Edit > Cameras' header, "Practice: don't send anything to the cameras". While it
  is on, Screens sends nothing to any camera: every camera command from every route (the Cameras tab's move, zoom,
  focus, home and stop, presets, slide and macro actions, remotes, `ptz stop`, Stop all and Claude's camera tools) is
  written to the activity log as what would have been sent ("Practice: would have sent Camera 1 to Piano"), and a
  slide's switch to the camera still happens, so a service's camera actions can be rehearsed without a camera moving.
  A held key or joystick renewing the same move is written once. Saving or deleting a preset is refused while
  practising (Screens would otherwise list a preset the camera doesn't have). Reading carries on: whether a camera
  answers, its presets and its picture. Turning practice on stops any move Screens already had going. It can't be
  forgotten: an amber Camera practice strip runs across the operator window in Show and Edit with the newest thing
  that would have been sent, and Edit > Cameras lists the recent ones. It is enforced in one place, the link
  `CameraLinks` hands out for each camera (`PracticeGate`), so no route goes round it. Kept in show.json
  (`cameraSettings.practice`), off in a new library. Only the operator turns it on or off: the connector can read it
  (get_cameras and get_now say it is on, with the last few things that would have been sent) but not change it, and
  its undo leaves it as the operator set it; an undo from the connector whose only change would be the operator's
  camera setup changes nothing, says "Nothing was undone", and leaves the step on the operator's undo list. Turning
  practice off or on writes a move still held afresh. Debug builds add the CAMERAPRACTICE suite (also in BUGFIX),
  against the pretend camera.
- Cameras: connecting to a camera no longer sends it a stop. A new link, Check camera, a saved login, camera control
  turned on, or a camera coming back after a dropout used to send two ONVIF Stop requests as it connected, which cut
  off a move someone was making on the joystick at that moment. Now a connect sends a stop only when Screens itself
  had a move on its way to that camera when the link went, and never while practising.
- Cameras: a camera action on slides and macros. One action sends a PTZ camera to one of its presets and, if asked,
  waits while it gets there and switches to it: "Camera 1 to Piano, then switch after 1 s". The wait is the preset's
  travel time (else the camera's, 1 s to start with) unless the action sets its own. It moves the camera even when it
  is on air (the church's decision). The latest action wins: a newer action on the same camera, or any newer action
  that switches, takes the place of a switch still waiting; Clear all and Clear to logo cancel a waiting switch and
  leave the camera going where it was sent. The switch runs the camera's switch macro (a camera action inside that
  macro, or inside any macro it runs, only moves its camera, so it can't set itself off again), else puts its video
  input on the video input layer; from a remote only the switch macro switches (a remote can't put a capture input on
  screen, as with `camera <name>`), and the camera still moves.
  A preset the camera doesn't have, a removed camera or camera control turned off does nothing and says so in the
  activity log; Edit shows the action in amber with why. Edit: the slide editor's and macro editor's Add action has a
  Cameras group (each camera, then each preset, to go to and switch, or only to move; Stop), and the action's editor
  has the camera, the preset with its picture, Switch to it or Only move it, and Switch after (mockup 03). Its chip
  on slide thumbnails has its own colour (Cameras, set like the other kinds with actionColors). Command words for
  slides, macros, the live tool and every remote route (TCP, UDP, OSC, HTTP, RossTalk): `preset <name|number> on
  <camera> [then switch [after <seconds>]]` and `ptz stop [<camera>]`; none starts with `camera`, which still puts a
  source on the video input layer. Help, Remote Commands lists them. Moving a camera the operator set up is allowed
  from a remote, switch included. Connector: slide_actions, create_macro and live take the words, and say why when a
  camera or preset isn't known (with the camera's presets); slide_actions keeps one camera action per camera on a
  slide (a new one for the same camera replaces the old) and leaves lighting cues and other actions as they were;
  live asks the operator first in Show, for a camera move or a macro that makes one (in Edit Claude may move a camera without asking); get_now shows a switch
  still waiting. Debug builds add the CAMERACUES suite (also in BUGFIX), against the pretend camera.
- Cameras: presets shared with the joystick. A camera's presets are its own numbered slots (0 to 127), the same ones
  the KB200 joystick saves and recalls: preset 2 in Screens is joystick button 2, so the dialpad's 0 to 9 are the main
  positions. Screens lists each camera's presets by number and name (read from the camera, again every half minute
  and on Read from the camera, so presets saved on the joystick show up), and keeps for each camera and slot a name,
  a small picture taken from the camera's stream when Screens saves it, and a travel time (the camera's own 1 s
  unless set per preset), in show.json (cameraPresets). Every preset is kept for every service. Save this position as
  a preset offers the dialpad's first free number, then the next free one, and shows which buttons are taken; a
  number the camera already has is saved over only after a second yes, and delete asks too, because neither can be
  undone on the camera. After every save and delete the camera's list is read back: a save the camera doesn't list
  fails and keeps nothing. Rename and travel time stay in Screens (the camera keeps the number). A slot the camera no
  longer lists (deleted on the joystick) is marked, and deleting it then only forgets Screens' notes. Recall moves the
  camera even when it is on air. The list, the save button and the preset's settings are views the Edit > Cameras tab
  hosts. Connector: camera_preset (list, recall, save, save_over, rename, set_travel, delete): Claude recalls freely
  in Edit and asks the operator first in Show; save over and delete always ask the operator; a save into a number in
  use is refused with the way to do it. get_cameras lists each camera's presets and the next free number. set_object
  never rewrites the preset notes, and Undo puts back Screens' notes, not the camera's slots. A save into a slot the
  camera didn't list starts fresh (no name, picture or travel time left from a preset deleted on the joystick).
  Saves, deletes and recalls go to each camera one at a time, so Claude and the save sheet can't both take the same
  free slot. A save from the tab is the operator's own undo step even though it lands after the camera answers.
  Pictures of presets saved over or deleted stay on disk while the app runs (Undo and Take back can show them
  again) and are removed at the next launch with those of removed cameras. A save, delete, recall or list read that
  is on its way when the camera's connection restarts or stops (a new login, Check camera, missed heartbeats,
  camera control off, quitting) now always finishes, with "The connection to the camera was restarted before it
  answered", instead of leaving the camera's buttons waiting. CameraStill takes one
  picture from a camera's stream (also for camera_snapshot); its next-picture wait and small JPEG follow Snapshots.swift
  in our Churchfront Video fork (onvif/all-together). Debug builds add the CAMERAPRESETS suite (also in BUGFIX) and a
  supervised probe for one real camera (CUESCREENS_CAMERAPRESETPROBETEST, which needs CUESCREENS_ALLOW_REAL_CAMERAS=1:
  saves into a spare slot only if free, recalls named presets timing the picture, goes back, deletes the spare
  slot). Checked on both church cameras on 16 Dec: saving into slot 50, reading it back, recalling 1 to 3 and deleting
  slot 50 worked and left their presets as they were; the church was dark, so whether joystick button N recalls
  ONVIF preset N and the real travel times are still to be checked with the lights on.
- Cameras, part 4: Edit > Cameras, a tab of its own beside Slides, Design, Macros, Timers, Messages and Props
  (draggable like them, and in the row only while camera control is on in Settings, Video inputs). On the left the
  cameras, each with its small picture, whether it answers, and a red On air tag on the one that is on air; in the
  middle the picked camera's live picture, large; beside it the controls: a move pad (hold an arrow to move, the
  middle stops), Wider and Closer (hold), focus Auto or By hand (Near and Far, held, renewed every second so a held
  pull keeps going and a let-go one always stops), Focus once, speed (Slow to Fast, kept per camera), Home and Stop.
  The live picture takes the arrow keys (move) and + and − (zoom) only after it is clicked, with a blue ring and a
  line saying so; Escape or a click elsewhere lets go, and letting go of a key stops the camera. The on-air camera
  is marked, not locked: the church decided a person framing a shot may move the live camera. The lower half of the
  tab and the save button are kept for presets (the next part); until then they list the camera's own preset numbers.
  The right column has the picked camera's settings, moved here from Settings, Video inputs (one Edit tab per
  component): name, Check camera (connects again and says whether it answers, its model and how many presets it
  has), address and port, login, the video input that shows it, the macro that puts it on air, its picture stream,
  travel time, and Remove. Settings, Video inputs keeps only the on/off switch, with a button to Edit, Cameras. New
  camera is in the tab's header. `edit cameras` (or `edit ptz`) opens the tab, `edit camera <name>` opens it on that
  camera. One connection per camera (CameraLinks) follows the library: made while camera control is on and the
  camera has an address, made again when its address, port or login changes or Check camera is pressed, and the
  camera left still and the connection dropped when it is removed or camera control is turned off.
- Connector: camera_move (pan, tilt and or zoom for 0.1 to 3 seconds, then stop), camera_stop (one camera or all,
  always allowed), camera_focus (auto, manual, once, near, far), camera_home and camera_snapshot (a still from the
  camera's picture stream, handed back as an image to Claude Desktop, Claude Code and Ask Claude). In Edit Claude
  moves a camera without asking; in Show it asks the operator first, and says when the camera is on air. They make no
  undo step (they change nothing in the library). Self-tests: CAMERATAB, also part of BUGFIX.
- Cameras, part 1 (nothing to see yet, and off): the engine that talks to the church's PTZ cameras over ONVIF, brought
  across from our Churchfront Video fork (branch onvif/all-together) into Sources/CueScreens/Cameras. It moves a
  camera (pan, tilt, zoom), stops it, sends it home, pulls focus by hand or turns autofocus on, and lists, recalls,
  saves and removes the camera's own presets. Presets use the joystick's numbers and may be saved to any slot from 0
  to 127 (the cameras drop higher ones, so those are refused before anything is sent); a slot already in use is
  written over only when the caller says a person agreed, and a save counts only once the camera lists it in the slot
  asked for (a new slot the camera doesn't list, or keeps under another slot's number, is removed again; 7 and 07 are
  the same slot). Moves last two seconds unless renewed, so a camera that stops hearing from Screens stops by itself;
  focus goes one request at a time, so letting go always ends with a stop, and a focus pull stops by itself after two
  seconds unless asked again; a stop is sent twice and retried if it fails; the camera is asked every five seconds
  whether it is still there. A camera's reply is limited as it arrives (256 KB, ten seconds for the whole reply),
  redirects are never followed, the HTTP login is given only to the camera's own address, and a login never prints
  its password. Renaming a preset is left to Screens' own list (ONVIF can't rename
  without saving the camera's current position over it). Nothing creates a camera link yet. A test copy (its own
  bundle id, or a self-test run) talks only to cameras on this Mac unless CUESCREENS_ALLOW_REAL_CAMERAS=1 is set for
  an agreed session with real cameras; the check sits under every request. Debug builds carry a pretend ONVIF camera
  inside the app for the self-tests (the CAMERAS suite, also part of BUGFIX), and a supervised probe for one real
  camera (CUESCREENS_CAMERAPROBETEST, which needs the switch). Checked on the church's two Tenveo cameras: both keep
  presets in slots 0 to 127 and accept, then drop, a save to slot 128 or above, which the read-back catches.
- Cameras: live camera pictures for the Cameras tabs, read from each camera's small RTSP stream
  (rtsp://<camera>:554/live/av1 on the Tenveo cameras: H.265, 1280×720 at 15 a second, no login), unless another
  address is set for the camera. Screens reads RTSP itself (H.264 and H.265, no outside libraries) and decodes on the
  Mac's hardware decoder; a stream opens only while a picture of it is on screen, is shared by every view of the same
  camera, says Connecting, Live with its size and frame rate, or Offline with the reason, and reconnects on its own
  after a dropped cable or a camera restart. A camera that wants a login gets it from the Keychain only (Basic, or Digest with or without
  qop=auth); an address with an impossible port says so instead of stopping the app; a login
  typed into an address is taken out. A test copy opens only addresses on this Mac (the pretend camera) unless
  CUESCREENS_ALLOW_REAL_CAMERAS=1 is set. What goes to the screens and the stream is unchanged: it still comes from
  each camera's video input. The reader comes from our Churchfront Video fork (RTSPFeed.swift, onvif/all-together).
  Not on any screen yet: the Cameras tabs use it. Debug builds add a pretend camera stream (H.264 or H.265 on
  127.0.0.1, with an optional Digest login), the CAMERAPICTURES self-test suite, and a probe that watches one camera's picture
  (CUESCREENS_CAMERAPICTUREPROBETEST with CUESCREENS_CAMERAPICTUREPROBE_URL).
- Camera control setup, in Settings, Video inputs: a Control PTZ cameras from Screens switch (off in a new library,
  and only a person turns it on), Add camera, and for each camera its name, address and port, its login, the video
  input it comes into the Mac on, the macro that puts it on air (a camera added as Camera 1 links to the Camera 1
  macro when there is one), its picture stream (empty for the usual rtsp://<address>:554/live/av1), how long a
  preset is given to get there before switching (1 second to start with, up to 10) and its speed, and Remove (Edit,
  Undo puts it back). Each camera has its own video input. The port is saved when typing ends. The login is typed in
  a sheet and kept in this Mac's Keychain exactly as typed (spaces included), never in show.json, a backup or anything
  Claude reads; the page shows only whether one is saved, and an empty password is refused with a plain reason. This sends nothing to
  any camera yet: moving them comes with the Cameras tab. Camera control is ONVIF, a public standard; the camera
  settings and login follow our own Churchfront Video fork's.
- Which camera is on air: a camera is on air while its video input shows on an enabled audience screen (the video
  input layer, the media layer or a canvas, the live slide or announcement: a picture-in-picture box, a shape filled
  with it or its theme's background; or a prop that is up), is the stream's input while the stream is live, or is
  fading out of one of those (a cut, a prop taken down, a slide or look change). A camera with no video input picked can't be told and counts as on air. It is shown
  as a red On air mark on the camera's card. It is information only: it never stops a slide or macro moving a camera.
- YouTube tab, Audio only: a tick box beside the link field. Ticked, a link goes to MeTube as an audio download
  (m4a, which plays here; Opus doesn't), and a YouTube playlist link brings every video in it. The tracks go into a
  music playlist in the Audio tab named after the YouTube playlist (shuffle and loop on, 3 second crossfade, like the
  starter music playlists), their files in Media/Music/<playlist title>, each named by its video's title; a single
  video goes into YouTube Audio; a video link copied from inside a playlist (watch?v=...&list=...) brings the
  playlist. Downloading the same playlist again adds only its new videos (a track whose file is gone comes back), and
  videos MeTube already has are brought in from it rather than downloaded again. The playlist is listed with the
  redownload preset, since a MeTube download archive otherwise hides every video it has seen. The tile shows progress as video downloads do, then what was added with Show in Audio; a track
  that fails is listed without stopping the rest. Unticked, nothing changes.
- Ask Claude, in Edit: a button in the top bar (Command K, and Ask Claude... in the File menu) opens a panel to type a
  request ("add a slide with the Christmas Day details", "make the countdown background Christmas-Scene1"). Claude
  works it with the church's Claude API key (the one Slides from audio uses), shows each step, then says what it
  changed, with Open beside each change, Undo all, and a follow-up field that keeps the conversation until Done.
  Each request is one undo step. Its model is its own setting in Settings, Connections, Claude Sonnet 5.5 by
  default; the app's other uses of Claude are unchanged.
- Ask Claude's scope is enforced in code: Claude is offered only the connector's own tools, without the ones that
  read files outside the library (read_document, import_library, import_propresenter, attach_chord_chart, and the
  bible tool's ProPresenter import), plus Anthropic's web search and web fetch for outside information. Every call
  is checked again before it runs (a batch call by call), and a file path outside the library and its media bin is
  turned down. Calls run through the same entry point and confirm gate as the connector, so deleting, going live,
  streaming and new sends to other devices ask first, in the panel. Going live or starting the stream asks twice:
  Allow, then Go live now, which can be pressed a moment after it appears; Esc or Cancel keeps it off air.
- Ask Claude in Show too: the same button, panel, conversation, model and key, at the same place in the top bar as in
  Edit (GO LIVE stays at the right end), with Command K and File > Ask Claude... working in both modes. Hidden only
  while Show's layout is being customised.
- Ask Claude asks before changing what is on air, in Show and in Edit. Before a call (each call of a batch too) that
  would change the presentation or slide on screen, the live playlist item, the announcements running, the look in
  use, props or a message on screen (or its style), or that sends a live command (next, clear, trigger, look, macro
  and the rest), the panel pauses with a red ON AIR line naming what is live and what would change, and Allow or
  Don't allow. Don't allow skips that call, tells Claude it was declined, and the request carries on; Esc is a no.
  What is live comes from the app's own state (what get_now reports), never from Claude. Changes to things not on air
  go through without asking; going live and streaming keep their own two steps; Undo all still takes the whole
  request back. The connector's own calls from Claude Desktop and Claude Code are unchanged.

### Changed
- Top bar: the time of day that sat just left of GO LIVE is gone, and nothing takes its place. It read like a
  timer but was only the clock (12-hour, with seconds). The one time at that end of the bar is now the figure inside
  the GO LIVE button, which shows only while on air: how long the stream has run (Live), or the recording (Rec); with
  both running it counts from the stream's start and carries the Rec badge, as before. The Schedule strip under the
  bar is unchanged, and the connector's `broadcast` status still gives `streaming_for_seconds` and
  `recording_for_seconds`. Debug builds add a check to BUGFIX and RECORDING (`golive.bar.noTimeOfDay`).
- Cameras: during a dissolve only the incoming camera shows On air, from the dissolve's first frame, on the Show and
  Edit camera cards, in get_now and in get_cameras; the outgoing camera shows not on air at once (owner's decision:
  no second where two cameras show On air). The outgoing camera is still partly on the screens until the fade ends,
  so Screens keeps it as quietly leaving, with no mark anywhere: a slide or macro camera action recalling a preset on
  it, and Claude moving it (camera_move, camera_focus, camera_home, camera_preset recall), wait until the fade ends.
  Nothing the operator does waits: their preset presses, arrow moves and a Follow a person they started go at once.
  A quick switch back and forth mid-dissolve leaves only the camera it replaced leaving, and that always clears when
  its fade ends. A cut leaves nothing leaving. A prop taken down or a look change likewise shows not on air at once
  and holds those moves until its fade ends. Debug builds add checks to SHOWCAMERAS and CAMERAS, and a mid-dissolve
  card to CUESCREENS_SHOWCAMERACARDSHOTSTEST (issue #120).
- Show > Cameras: Close, Waist and Full are toggles, and the Stop following button is gone. The shot the camera is
  following with is lit, pressing the lit one stops following and pressing another changes the shot. Stop all camera
  movement, Command-period, Cameras > Stop Following a Person and practice still stop it. The camera card was reworked
  in every state (owner's review of the installed card): the "Follow a person" caption is gone (one person mark leads
  the row, and the buttons' tooltips say what they do); what following is doing ("Following", "Can't see them", "No
  one found", "Stopped following") shows in the card's state, top right, in a few words, with the full sentence in
  its tooltip, and a stop clears itself after a few seconds instead of a yellow sentence under the card; the state
  says "At 1" or the preset's name, never "At Preset 1"; "Not answering" and a preset that didn't move are said
  short, with the reason in the tooltip; while practice is on the state says "Practice". The preset the camera is at and the shot it follows with are lit in the
  strong selection colour (owner preference: a strong colour for what is selected, red only for on air), and while
  it follows someone no preset is lit. Preset buttons and the shot toggles share one height, type size and style.
  The camera_tracking connector description says how the operator now starts, changes and stops following
  (issue #116).
- Cameras: the camera screens say less (owner feedback, issue #112, and the pinned taste-skill and macOS design
  reviews). Fields in camera setup are a short label over the control, with the explanation in its tooltip; the
  switch macro picker lists macros by their own names ("Camera 1", not "The Camera 1 macro") with "Video input only"
  first; preset buttons and rows say the number, or the name when it has one, never "Preset 2"; the preset row shows
  Joystick instead of a second copy of the number and a "saved on the camera or joystick" line; the preset's
  settings drop the empty picture tile and its captions; the last preset request's result shows once, not twice;
  "Read from the camera" is a refresh button; the practice switch says Practice (its tooltip says the rest); the
  keys the picture takes, the login sheet's Keychain note, the save sheet's joystick note and the no-address note on
  an empty picture are tooltips, not captions; a long camera state line in Show > Cameras shows in full as its
  tooltip. Show > Cameras shows
  each camera's picture across the column with smaller preset buttons under it, and "Presets and camera setup in Edit
  mode…" is a real button, Camera setup. Preset rows in Edit > Cameras highlight on hover, have a right-click menu
  (Go) and can be picked with VoiceOver and Full Keyboard Access.

### Fixed
- MeTube downloads: a download that MeTube lists nowhere for a moment is no longer reported as failed. MeTube
  takes a finished download out of its queue, writes its state to disk and only then lists it as done, so a check
  landing in between (more likely after a large file) found nothing; the app then said "MeTube stopped listing the
  download" although it finished, and a text asking for a video got a failure. A download is now followed until it
  is listed as done, for up to 30 seconds out of the lists, and then brought in. One really removed in MeTube is
  reported after that. In a playlist, a video between lists while the others had finished was left out without a
  word; it is now waited for. The same for audio-only downloads.
- Text Ask Claude: the reply when a download fails is whole sentences ("The download failed. ... Nothing was added
  to the service."), no longer cut off in the middle of a word or wrapped in "The video (...)".
- Ask Claude and the connector froze the window for seconds on a large library: every tool call re-read every
  presentation, before and after, to list where the library sends to. Each presentation is now read once and again
  only when it changes.
- Stream lower third: a four-line slide shows every line. The bar drew at most three lines of words, ended the third
  with an ellipsis, and shrank them to about a third of their size (about 26 px at 1080p) whatever the bar's height,
  padding or line size. Now every line is drawn at the line's own size, and Shrink to fit makes the words smaller
  only when they do not fit the bar: four lines in the stream's bar (278 px tall, 72 px words) draw at about 43 px,
  and at the full 72 px in a bar of about 430 px. With "Fit the bar to the words" on, the bar also grows taller to
  hold the lines at full size (it already fitted its width to them), up to the room above its bottom gap. Slides of
  one to three lines that fitted before look exactly as they did (the two-line pictures match pixel for pixel).
  Debug builds add checks to LTBUILD and BUGFIX (ltLines): the stream's design with a two-line and a four-line
  slide, as designed, with the bar fitted, and in a taller bar.
- Stream lower third: a long slide builds all the way. A scripture slide (a verse, its reference and its copyright
  line, about fifty words) froze on the stream part way in: the bar half up and only "For God" showing, for as long
  as the slide was live, while a two-line lyric built fully. The video outputs draw a building lower third frame by
  frame only until the build is over, and that end was counted for 12 words whatever the slide held (1.1 s, where
  this verse needs 2.9 s). They also stopped without drawing the finished frame, so when the main thread was busy
  as the slide went live (every screen laying out the long verse) the last frame drawn, from 0.3 s in, stayed up.
  The end is now counted from the words in the bar (each line's own build), and the output draws one more frame
  once the build is over, so the frame that stays is the finished one, shrink to fit applied. Lyrics build as
  before. Debug builds add the LTBUILD suite (also in BUGFIX): the stream's lower third design with a long verse
  and a lyric, through the output compositor, with the app free and with the main thread held for 1.2 s.
- Cameras: zoom works. Wider and Closer in Edit > Cameras, the + and − keys on a camera's picture, Claude's
  camera_move zoom and Follow a person's zoom (while the camera wasn't turning) sent a ContinuousMove with a PanTilt of 0, 0 beside the zoom, and the
  church's Tenveo cameras take that as a pan and tilt stop and ignore the zoom, so nothing moved. A zoom on its own now
  goes without the PanTilt (a pan still sends both axes). Stopping also had to change: those cameras take a Stop of
  pan, tilt and zoom as a pan and tilt stop and let a zoom run to the end of its range (their move timeout doesn't end
  it either), so every stop now sends a Stop of both and then a Stop of the zoom alone, which does stop it. A zoom
  let go while panning, or a pan let go while zooming, is stopped on its own before the next move. A zoom held while
  panning still sends both axes in one request; whether those cameras then zoom is not yet tried. Tried on Camera 1:
  zoom in and out start on press and stop on release. Show > Cameras cards get Wider and Closer too (held to zoom,
  dimmed while locked by the Show profile or while the camera isn't answering; zooming by hand ends Follow a person,
  as any move by hand does). Debug builds add checks to CAMERAS and SHOWCAMERAS (issue #125).
- Cameras: a PTZ camera's Upside down turns only its picture stream (Show and Edit camera cards, preset pictures,
  stills for Claude, what Follow a person reads) and keeps pan and tilt matching that picture. It never turns the
  camera's video input: the media layer, the video input layer, Stream, Stream NDI and every screen show the USB input
  as it comes, since the camera flips its own HDMI picture. The code never turned the input; the checkbox's tooltip and
  the connector's descriptions now say so. Debug builds add the same checks to CAMERAS (and so BUGFIX) and a new
  VIDEOINPUTS suite (CUESCREENS_VIDEOINPUTSTEST): with Upside down on, the switch macro puts the input live with no
  adjustment, it renders unturned on the video input and media layers, the frames match those with Upside down off,
  the preview is turned and moves go out as asked (issue #123).
- Show's right-column tab (Messages, Timers, Props, Macros, Cameras, Sync) reopens on the one last picked, between
  launches, for each Mac user. It always opened on Messages before: the tab was a fixed default that was never saved.
  The choice is kept by the tab's name, so dragging tabs to a new order keeps it. When the saved tab is not in the row at
  launch (Cameras with camera control off, Sync hidden), Show opens on the first tab in the operator's order, and a tab
  that leaves the row while open now shows that first tab too, not always Messages. get_now's view reports it as
  show_tab. Edit's tab and Show's lower panel tab were already kept between launches and are unchanged. Debug builds add
  tabsKept checks to BUGFIX.
- Cameras: on air now follows each camera's switch macro. A camera is on air when the input its switch macro plays is
  showing; the video input linked in setup is used only for a camera with no switch macro (or one that plays no live
  source). A live source the macro plays on the video input layer counts first; one it plays on the media layer
  counts only when there is none, so an NDI or window backdrop is never taken for the camera. Double-clicking Camera 1
  in Show > Cameras marked both cameras live: the two MS2109 dongles show up as "USB
  Video" and "USB Video 2", the links were crossed against what the (correct) macros play, and the sidebar never
  redrew when the dissolve ended, so the camera fading out kept its On air mark. On air now draws again as soon as a
  fade ends, so once a transition is over exactly one camera is live. When two cameras' macros play the same source,
  the one switched to last is on air. The same rule drives the cards, get_now, get_cameras, Follow a person and
  Claude asking before moving a camera. Where a camera's linked input differs from what its switch macro plays, Edit >
  Cameras shows a small warning triangle by Video input (the words in its tooltip), and get_cameras adds
  `switch_macro_input` and `input_note`. Debug builds add the owner's crossed setup to SHOWCAMERAS (and BUGFIX),
  on-air rules to CAMERAS, and CUESCREENS_CROSSEDCAMERASHOTSTEST (the tab before, during and after a double-click)
  (issue #118). TRACKING's angle-of-view checks now feed the tracker pictures at fixed steps on a test clock, so
  they no longer depend on how many pictures a busy Mac decodes.
- A video input another app is holding no longer quits Screens: the capture session is left stopped and the activity
  log says the input couldn't be opened (AVFoundation throws when a session starts with no camera in it; found when
  the Camera 2 only macro ran in a test copy while the installed app held the USB input).

### Connector
- get_cameras lists the PTZ cameras: whether camera control is on, each camera's address, video input, switch macro,
  travel time and speed, whether its login is saved (never the login), and whether it is on air. It moves nothing.
  get_now adds which cameras are on air when camera control is on. get_object and set_object take kind camera:
  Claude can rename a camera and change its travel time and speed, and remove one after the operator says yes;
  adding a camera, its address and picture stream, its video input and switch macro, and the setting cameraSettings
  (camera control on or off) are the operator's, read only from the connector. undo and take-back from the connector
  leave all of that as the operator set it: they never turn camera control on, bring back or take away a camera, or
  change a camera's address, video input or switch macro.
- metube download takes audio_only: a video's or a whole YouTube playlist's sound into a music playlist, as the
  YouTube tab's Audio only tick box does. Anything still downloading after nine minutes is picked up by asking again.
- The connector reaches the YouTube tab's videos as the tab's menu does: metube list numbers them, and play (on the
  media layer now), add (to the end of a service, as a slide) and remove (out of the tab, its file to the Trash, after
  the operator says yes) take a video by its number, title, YouTube id or link. The live command media <name> also
  finds a YouTube tab video by its title, since those are no longer in the media bin.
- undo list gives today's changes as Edit's Changes today popover lists them (who, what, when), and undo change takes
  back one of them, leaving later changes alone; when a later change touched the same things, the operator is asked.
- edit_slides takes a slide's Audience look (audience_look_id) and Advance at zero (advance_on_timer_id) by name as
  well as by id, and a wrong name lists the right ones.
- get_show's summary names the message styles; its media section adds the media bin's collections and the YouTube
  tab's videos.
- The connector's instructions describe the window as it is now: Show for running the service (its right column,
  the lower panel, GO LIVE) and Edit's tabs for setting it up (Slides, Design with Message styles and Brand, Macros,
  Timers, Messages, Props), countdown slides, going live by the clock with a macro, and never going live unasked.
  The live tool lists Design's message styles, transitions, brand and logo pages and its sidebar's sections, and says
  show mode on is the slide editor's Done; open says a slide number opens the slide editor. slide_actions no longer
  says macros are dragged onto slides in Show: they go on in the slide editor or from Edit, Slides' Macros drawer.
  Help, Remote commands lists edit's six tabs.

### Fixed
- Cameras: leaving a camera still is now ordered and waited for. When a camera's connection closes (removed, its
  address changed, camera control off, Check camera) a move or focus request still on its way lands first, then the
  stop goes out twice (each retried once); a camera that wasn't moving gets no stop, so a joystick move isn't cut
  short. Quitting waits for those stops, at most 1.5 seconds. The on-air watcher does nothing while camera control is
  off or there are no cameras. A typed camera port that isn't a port keeps the port it had instead of going back to
  8080.
- Cameras: a key held on the camera picture in Edit > Cameras can no longer leave a camera moving. The held keys
  are let go, and the camera stopped, when the window stops being key (Command-Tab, another window, an alert), the
  app stops being active, Command, Option or Control goes down, or the mouse goes down outside the picture (which
  also takes the keys away from it). "+" and "=" count as one key, as do "-" and "_", so a Shift change between press
  and release still stops the zoom. A teardown waits at most a second for a move or focus request still on its way,
  then sends the stops anyway. Move left and Move right in the Edit tab row's menu step past a hidden tab.
- Edit > Cameras looks: red is only for On air (a camera that doesn't answer is marked amber, here and on its
  picture), one On air mark per card, the controls box runs to the picture's bottom edge, the preset save button
  stays readable while it does nothing, cards show a hover, and the empty tab has its own New camera button.
- The connector's get_now (and get_show's live section) now reports a slide live on the announcements layer.
  It only read the slide layer, so an announcement showing over the media on an output looked like nothing was
  live, and an agent editing that slide couldn't tell it was on air. live.announcement now names its
  presentation (with its id, since a playlist can hold its own copy with the same name), slide, group, words
  and playlist item, as live.slide does; live.on_screens lists each enabled audience screen with the layers
  showing on it now (video, media, slide, announcements, props, messages); and get_now's selected_slide.on_air
  names the layers the open slide is live on. The get_now description changed, so the Claude extension's
  connector needs refreshing when this is installed.
- Downloads through MeTube save into a library on another disk again. The file MeTube sends arrives in the
  Mac's temporary folder on the start-up disk, and moving it straight onto the library's disk failed with
  "couldn't be saved in the folder YouTube", whatever the video's title. It is now copied into the YouTube
  folder under a hidden name first and swapped in from there. A video MeTube still lists whose file this Mac
  couldn't save is reported instead of being downloaded again, and a download is asked for again only when
  MeTube no longer has the file.
- When MeTube takes a link but no download comes of it, the YouTube tab and the connector now say why in a full
  sentence, with MeTube's own message when it gave one, instead of stopping at "MeTube didn't start a
  download." A download of the same video someone else started is followed to the end, a finished copy MeTube
  already had is brought in, and the app waits a few seconds for MeTube to list a new download before giving up.
- Taking a live looping deck out of its playlist no longer leaves it cycling the screens. Before, when the
  announcements on air (or a looping deck on the slide layer) had their playlist entry removed or replaced by a
  copy, their auto-advance ran on for a deck no longer in the service, flicking the media layer through its
  cards; Clear media only lasted until the next card. Now, whenever a live presentation's playlist item is
  removed, replaced or its playlist deleted, by any route (the sidebar, the connector's update_playlist and
  set_object), what is on screen stays put and its auto-advance and countdown advance stop; Clear media then
  stays clear. A reorder that keeps the item leaves the loop running. The connector's edit_playlist now turns
  down removing the live announcements' item, as it already did a live slide's.
- The Macros drawer in Edit > Slides (the grid button next to the clock) works again: drop a macro tile onto a
  slide in the slide strip, or onto the slide canvas, to add that macro to the slide's actions, the same as
  Actions > Add action. The slide under the pointer lights up with a plus while a tile is over it, a dropped
  slide is picked so its new action shows in the inspector, a macro is never added twice, and nothing runs or
  goes live on the drop. Show mode's slide-editing lock turns the drop down. The button's tooltip is "Macros".
- Adding a YouTube link that MeTube downloaded before no longer fails with "Already recorded in the download
  archive". A video already in the YouTube tab is found and picked; one MeTube still lists as finished is
  brought in from MeTube; one whose file was deleted on the server is asked for again with the MeTube preset
  named "redownload" (`{"download_archive": null}` in the server's YTDL_OPTIONS_PRESETS). If the server has no
  such preset, the tab says so in one line. Downloads are matched by the YouTube id in the link, so watch?v=,
  youtu.be and shorts links to one video count as the same video.
- Switching from Show to Edit opens the Slides canvas for the selected presentation and slide. With no
  selection, it starts with the first presentation in the service or library. Choosing slides, changing
  presentations and navigating the service in Edit leaves what is on air alone. Show closes the canvas.
  The editor's Done always returns to Show with the edited presentation selected and its slides in view, whether
  the editor was opened from Show or in Edit (Edit's Slides tab has no slide browser to go back to); it never sends
  a slide live. Edit as text applies changed words
  when leaving the editor. The connector's open tool takes a slide number in canvas order and get_now
  reports that number as canvas_n while editing.

### Changed
- Design's source list is a plain Mac source list. Every row is one line: a grey icon in one slot, then the name,
  with the full name in its help. The second lines and badges are gone: a theme's types are on its page (Default
  theme for), a lower third's looks and a message style's messages under Used by, a canvas's size under its name,
  and the show's transitions on the Transitions page. Only On air (red) and On stage stay, as one small dot and word
  at the row's end. Section headers are small grey titles with the + and the fold chevron at the trailing edge;
  the title still folds the section. Each + is labelled for what it makes. Selection is unchanged.
- Design's pages drop the sentences under their headings that explained the screen: Looks, Message style, Canvas,
  Transitions, a stage layout, and a lower third. Drag and snap hints moved to the help on the canvases they
  describe, and empty lists say None, No look or No message.
- Show's YouTube tab is where downloaded YouTube videos live: a grid of them with YouTube's thumbnail and title,
  no sidebar, searchable from the field at the top, with filters for the current service, sort and size. The same
  field takes a link, or words for the top YouTube match, and downloads in progress show as tiles in the grid.
  Click plays a video on the media layer once, holding its last frame; drag puts it on a slide; the menu adds it
  to the service, opens it on the web, shows the file or removes it. Downloads go to the library's Media/YouTube
  folder and no longer into the media bin. The connector's metube tool says when a video was already downloaded
  and lists the tab's videos (list).
- Show's Bibles tab is compact: versions and options on one row, the reference with Make slides, Add to service
  and Show now on the next, the verse preview below. The paragraph of instructions is gone, and no text is under
  11 points.
- Show's macro buttons no longer drag onto slides, and Edit > Macros' empty note no longer mentions dragging. Macros
  go onto a slide in the slide editor (Actions > Add action), or from the Macros drawer under Edit > Slides.

### Added
- Macros are one ordered list, the same in Show's Macros tab (grid and list) and in Edit > Macros, with no groups.
  Edit > Macros is now a list like Timers and Messages: drag a row to change the order, or use Move Up and Move
  Down on its right-click (also offered to VoiceOver). Show runs the prepared order and can't reorder. A library
  saved with macro groups loads in the order Show listed them (each group, then More, then macros in no group), so
  no button or number key moves; the groups are then dropped. The "On the page" row in a macro's settings is gone.
- Each macro can have a key of its own, set in Edit > Macros in the macro's settings (click Key, press the key;
  Clear takes it off). One key on its own: a letter, number, punctuation key or F8 to F11, F13 to F19. A key a song
  section, a menu command, the clear keys (F1 to F7, F12), the arrows or Space use is refused with the reason, and
  two macros can't share one; a song section can't take a macro's key either. Without a key, the first ten macros
  still run from 1 to 9 and 0 by position; a key given to a macro wins over a position number, and a macro with its
  own key gives up its number. Keys work in Show mode only and outside text boxes, as the number keys did. Each
  button in Show shows the key that runs it. A duplicated or imported macro never brings a key another macro has.
- Connector: get_object macro lists every macro with its position and the key that runs it; set_object macro takes
  key ("Q", "F8", null to clear) and position; create_macro takes key and position, and saving one again by name
  keeps its key, icon and Stays lit. The macro_collection kind is gone (it answers that macros are one list); the
  remote catalog's macroCollections is always empty. The MIDI map's Trigger macro note runs the nth macro in the
  list; its Select macro collection note is still taken but selects nothing and is no longer listed in Settings.
- A scheduled go-live no longer needs an end. In Settings > Library and backups > Scheduled going live, each time
  ends with No end (the default for a new time: the stream stays live until the operator ends it), Ends after a
  number of minutes, or Ends at a time. Schedules saved before keep the end they had. The connector's broadcast
  schedule entries without minutes or until have no end. Status gives each entry's end ("by the operator",
  "at 11:45", "after 90 min") and the countdown's scheduled_end. The operator's countdown and Claude's
  confirmation say "until you end it" ("Let Claude schedule the stream to go live Sunday 11:10 until you end
  it?"). A no-end time first seen after its start (the app opened late) still goes live, after the full warning,
  up to an hour after the start. schedule_from_service_times and "Add one for each service time" still end after
  90 minutes.
- Each scheduled go-live can run a macro (Run macro under its row; the connector's schedule takes macro as a name
  or id), for example a pre-live look and the announcement loop. It runs just before the schedule starts the
  stream, and not when the time is cancelled, skipped or already live. It does only what its steps say, so the
  camera layer stays as it is unless the macro changes it. The countdown, status and Claude's confirmation name it.
- A slide can use a dedicated audience look while it is live. Returning to another slide restores the show's
  look automatically. In the slide inspector, Advance at zero can show the immediately following enabled slide
  in the same presentation when a running countdown expires, using the same timer as the onscreen digits.
  A blank slide after the countdown can set the Default look and clear the media, announcements, props and
  messages layers with its own actions, which leaves the video input (the camera) live on the stream.
- Design has a Brand group: Colours and fonts, and Logo. The logo moved there from Settings, General, which keeps a
  line naming it with Edit in Design. Colours and fonts holds the church's accent, dark and light colours, a heading
  and a body font, and its other colours by name, with a sample card. New themes, lower thirds and message styles
  (Design's +, set_theme, and set_object without an id) start from the brand: words in the body font and light
  colour (a lower third's first line in the heading font, its second line in the accent), on the dark background
  or bar, edges in the accent. design_graphic and dress_service draw in the brand's colours when no palette is
  named, and in its fonts when this Mac has them. Things already made are left alone, and a library with no brand
  makes everything as before. The connector reads and writes it as the setting brand. Tools/brand/gcc-brand.json
  holds the church's brand guide colours and fonts, ready to put in the library.
  The Brand page follows Design's inspector layout: a sample that fills the centre, and on the right the main
  colours, the heading and body fonts (Font and Weight, with the app's own font as the Font menu's first choice and
  a warning when this Mac lacks the family), and the brand's other colours in a list. One colour from the list is
  edited at a time (name and colour), with + and − under it, Delete and a right-click Remove, and drag to reorder.
  The source list's Brand rows are one line each, like the rest of Design's.
- Import from ProPresenter, in Bible > Versions and in Settings > Library: lists the Bibles ProPresenter has on
  this Mac (its Bibles folders for the user and for the Mac, one entry per file, the newer copy when both have it),
  by name and abbreviation with a checkbox each, marks those already in the library, and imports the ones picked.
  This brings in the versions the church licenses through ProPresenter (NIV, ESV, NLT, The Message, The Passion
  Translation) and the public-domain Ukrainian Bible. ProPresenter's files are only read, never changed. Import a
  file takes a single .rvbible too. The connector's bible tool lists them (propresenter) and imports chosen ones
  (import, with the operator's say-so; install still works as the old name).
- ProPresenter Bible files are read in both of their forms: a Digital Bible Library bundle of USX books (verse
  milestones with or without end markers, poetry, tables; introductions, titles, headings, footnotes and
  cross-references left out) with its name, abbreviation and copyright line from the metadata, and an SQLite Bible
  whose books are matched by number, so "John 3:16" finds the Ukrainian text and the slides keep its own book names.
- Verses a version prints as one passage ("16-18" in The Message) are kept together: any verse in the range finds
  the whole passage, labelled "John 3:16–18", and side by side it shows once beside the other version's verses.

### Changed
- A book a version doesn't have says so plainly: "Genesis is not in this translation (TPT)." Side by side, its
  column reads "(Not in this translation)".
- A version imported with the abbreviation of one already in the library replaces it (any older copy under another
  file name goes too), so the versions the Bible panel last used, and saved settings that name them, keep working.

### Removed
- Downloading Bible versions from a public GitHub repository, its link, and the connector's download of them.
  Versions already in a library stay until removed or replaced by an import from ProPresenter.

### Changed
- The stage quick phrases are kept in the library, not built into the app. Edit's Messages tab lists them under
  Stage screens as Quick phrases (or type `edit phrases`): change, reorder, remove and add them, or go back to the
  first five. Show's Stage card shows the library's phrases. A show from before keeps today's five: Wrap it up, Two
  minutes, Go to chorus, Stretch, Watch me. The connector reads and writes them as the setting stagePhrases.
- A timer's settings in Edit's Timers tab list Where it shows, with a link to open each place in Design or Edit:
  stage layouts' timer boxes, and their current and next slide boxes while a slide naming it is up; slides; the
  themes that draw those slides (the presentation's own, and any a look sets); lower thirds a look shows the words
  in; messages; and props. Make a countdown slide adds a slide showing the timer to the Countdowns announcement
  (made if missing). The connector's setup tool timer does both (action where or countdown_slide).
- A countdown slide (one whose words name a timer) has Start timer when shown, in the slide inspector's Timing,
  on for every slide Make a countdown slide adds. Going live starts the timer only if it is not already running,
  so coming back to the slide never resets a countdown on its way down, and clearing the slide leaves it running.
  Timers counting to a time of day or to the next service are never started by a slide. Slides from before are
  off. The connector sets it with edit_slides start_timer_when_shown, reads it in get_presentation detail, and
  timer countdown_slide takes start_when_shown.
- Messages share their look. How a message looks on the audience screens (font, place and bar colour) is a
  message style, edited in Design under Message styles, with a preview and the messages that use it. Each message
  picks a style in Edit's Messages tab (Look), with a preview, Edit style in Design, and Give it a style of its own
  when it shares one. A show from before gets one style for each different look its messages had, with identical
  looks merged, so every message looks as it did. New messages take the first style. Each message still stores its
  own font, box and bar, kept in step with its style, so an older copy of the app draws it the same and a message
  saved by one is given a style again on loading. The connector reads and writes styles as message_style, and a
  message's style, box and fill there change its style (so every message that picks it).
- Edit mode is laid out as tabs: Slides, Design, Macros, Timers, Messages and Props. They have their own look,
  can be dragged into the operator's order (kept between launches; Reset tab order on the right-click menu), and keys
  and commands find a tab by its name, so a new order never changes what a key does. Macros, Timers, Messages and
  Props have no service sidebar and no slides: the list in the middle, its settings on the right. Slides keeps the
  sidebar, the slide grid and the inspector, without the media and audio browser or the Program and Next monitors.
  Design keeps its whole-window layout. Edit's right column holds only the inspector.
- Edit's tab bar has an On air line (what is up now; a click opens it in Slides) and a Changes today button whose
  popover lists every change with Undo, Claude's marked.
- Props are made and drawn in Edit's Props tab: the list in the middle, Open in editor swaps it for the canvas, and
  the right column has the prop's settings or the picked object's. Design no longer has a Props section, and its
  links to a prop open the Props tab.
- Each message shows on the audience screens, the stage screens (as the stage message) or both. Old messages stay
  on the audience screens. Hide message takes down what a message put on stage, never a typed stage message.
  Edit's Messages tab can list just one kind; edit stage opens it on the stage messages.
- Show's Messages tab has one Stage card: the stage layout in its header (a menu per stage screen when there are
  several), then the stage message and its quick phrases. The Stage tab's words (show stage, Stage key) open it.
- Show's tabs can be dragged into the operator's order too (show tabs <names>, show reset tabs).
- Show's lower panel is opened and closed by one top-bar button, on the tab it had last. Media, Audio, Bibles and
  YouTube are tabs inside it, which can be dragged into order (view panel tabs, view panel reset tabs); the panel
  remembers its tab and whether it is open. The media and audio keys, menu items and commands open it on their tab.
- The slide inspector has Background: Choose… (a picker over the media bin, or a file from this Mac) and Run a
  macro. Dragging a picture or video from Finder or the bin onto a slide still sets its background.

### Added
- Show's lower panel has a Bibles tab (the Bible sheet in the panel: versions side by side, Return puts the passage
  on screen in the scripture theme) and a YouTube tab (a link, or words for the top match, sent to the church's
  MeTube server, with progress; finished videos land in the media bin, ready to play). Both reuse the existing
  Bible and MeTube features. Fork-only.
- edit tabs <names> and edit reset tabs; view bibles|youtube|panel; get_now's view reports the Edit and Show tab
  orders, the lower panel's tab and its order.
- Text commands for the operator window's switches, so remotes and the connector's live tool reach what the View and
  Screens menus do: view monitors|service|playlists|media|audio|mixer [on|off|toggle] (no state flips it, as the menu
  does), customize show [done], screens identify and screens reopen (also identify displays, reopen output windows),
  and key <command>, which runs any command in Settings, Shortcuts by its name or menu title. Help, Remote commands
  lists them, and the connector's get_now says which parts are showing (view).
- The connector knows the website box: edit_slides takes website (an address sets the slide's website box, adding one
  as the editor's Add, Website does; "" removes it), get_presentation lists each slide's website, and get_object and
  set_object describe the stored shape (a shape element whose source is media of kind web) and the stage layout's
  website item. Media of kind web is described as a box's fill, never a background or layer.
- Edit's workspace bar shows the count of Claude's changes today again ("2 AI changes today"); a click opens Slides,
  whose Changes list has each one with Undo.
- The macro icon menu (Edit, Macros) starts with Default (bolt), so a chosen icon can be taken back.

### Fixed
- A message's Shows on (audience, stage or both) is kept when the library is opened again; it was read back as
  audience. Saving a message again by name from the connector keeps where it shows.
- A folded section of Edit, Design's sidebar can be opened again. Each section (Looks, Themes, Stage layouts, Lower
  thirds, Props, Canvases, Show) has a chevron that is always shown, and a click on the chevron or the title folds or
  opens it. The system's own sidebar folding is off: its chevron showed only on hover, under the section's + button,
  so a folded section had no way back. Which sections are folded is kept between launches under a new setting, so
  every section starts open, including ones folded before. A + opens its section, so what it makes is in view. The
  Lower thirds + no longer shows a menu arrow that looked like a second chevron. Remotes and the connector's live
  tool fold and open them too (view design <section> [open|fold|toggle]); get_now's view lists the folded ones.
- Show mode's Record gate works again. It covers the GO LIVE button and the Stream panel: open (standard), locked (the
  button carries a lock and still opens the panel to watch, with a line saying so and its buttons off) or hidden (no
  GO LIVE in Show mode, it keeps its place, and View, Stream beeps; a panel left open shows again in Edit). Customize
  Show Mode puts its badge on GO LIVE. It used to do nothing since the Record tab became the Stream panel. Its
  standard is now open, as GO LIVE has been, so no library changes unless it was set. Remotes are not gated, as before,
  and a scheduled go-live's countdown bar is unchanged. Clear all still leaves the video input up (removed on purpose).
- Wording that still pointed to Setup mode, the Record tab or Broadcast mode now names Settings, Screens; the Stream
  panel (GO LIVE, Setup); and streaming on this Mac. The connector's broadcast tool describes the GO LIVE panel. README
  updated to match.
- Stream panel, Setup: a Recording section (Record when streaming, recording quality, the recordings folder, and a
  link to Settings for the folder and going live by the clock) and a Remotes section (Let remotes go live, which
  asks before turning on). They are the same settings as Settings, Library and backups, and Settings, Control,
  Network.
- Settings, Shortcuts: every menu command with its key. Click a key and type a new one (Command or Control with a
  letter, number or punctuation key; Escape stops). A key another command already has, or one the Mac keeps (Quit,
  Minimize, Copy and the like), is refused with the reason. Each changed key has its own reset, and Reset to
  ProPresenter defaults puts every one back. Kept per Mac, in its preferences, not the show file. The menus, Help
  (both pages) and the tooltips show the keys in use. An older key a command now uses belongs to that command. The
  connector reads and sets them as setting shortcuts ({value: {timers: "Control Shift K"}}, "default", reset_all).
  General's Keys text moved there, with a link from General.
- Settings, Shortcuts: Song sections. Each section key (Verse 1 to 6, Chorus 1 to 3, Bridge 1 to 3, Pre-Chorus, Tag,
  Intro, Ending, Outro) is listed with ProPresenter's default and can be recorded and reset like the menu keys, as one
  letter or punctuation key on its own (numbers stay Show mode's macros; a key another section has is refused). Each
  section's first slide in the slide grid shows its key. Help follows the keys in use. The connector reads and sets them
  in setting shortcuts ({value: {sections: {verse2: "Q"}}}); go to <section> and section <name> are unchanged.

### Changed
- Edit's Slides and Design give the whole right column to the slide inspector again, and Macros to the macro editor,
  as before the shared column: no output previews, playheads, mixer or tabs above them, and Changes today back to its
  full height. Show mode and Edit's Timers and messages keep the shared column (previews, then the tabs).
- One right column in Show and Edit, drawn by the same code in the same order. At the top, the Outputs previews:
  Edit's (one screen large, several in a 2-column grid, the meter and mixer button beside them, a drag divider for
  their height) with Show's multi-select picker, so any set of screens can be shown; the choice and the height are
  kept between launches, and Show's earlier choice carries over. The area stops at the pictures' bottom instead of
  leaving an empty band, and the divider never takes the room the panel below needs. On-air screens get a red edge.
  Then what is timed on the outputs and the mixer, then one tab bar in Show's order and style: Messages, Timers,
  Stage, Props, Macros and Sync. In Edit the tabs also make and change things in place (New timer, New message, New
  prop in Design, New macro; an edit button on each timer, message and prop, and Edit macro on a macro's right-click).
  Edit's Slides and Design show the slide inspector in place of the tabs, Macros the macro editor. Sync is a tab in
  both modes, hidden in Show mode unless the church's Show profile opens it. Remote words and the connector's live
  tool: previews all | only <screen> | add <screen> | remove <screen> | bigger | smaller | reset | <points>, and
  show sync. Older names still work: a request for the Record tool opens the Stream panel.
- Changes today, under the slide and macro inspectors, is shorter (150 pt) to leave room for the previews above.
- Removed Edit's Record tab. The Stream panel (GO LIVE) does everything it did: the stream screen, sound and channels,
  Record and its quality, destinations with server and key, Go live and End, the ffmpeg warning and the meter; the
  next scheduled go-live is in the Schedule strip. The connector's recording and stream tools are unchanged.
- Removed the separate Edit tool views (timers, messages, props, macros and stage lists) and Show's old outputs strip and
  meter bar, replaced by the shared views above.
- One home for timers, messages and props. Settings no longer has a Timers, messages and props page. Timers and
  messages are made and changed in Edit mode's Timers and messages workspace: New timer and New message sit over each
  list, and each card's edit button opens its editor in the tools column (a timer's kind, length or time, overrun and
  cues; a message's text, blanks, text style, position and bar color), with All timers or All messages to go back and
  Delete (asked first). Props are made and changed in Design, in a Props section beside lower thirds, since a prop is
  drawn on the same canvas; the Props tab and Show mode's Props tab link there, and a prop's tile has Edit in Design.
  Show mode's operator panel still runs them all, and still makes a quick message or timer mid-service. Every old way
  to the Settings page goes to the new home: the Settings sidebar's Show rows (Timers and messages, Props, Macros) are
  links into Edit mode, and settings items, settings timers, settings messages and settings props open the editors.
  New commands for remotes and the connector: edit timer <name>, edit message <name>, edit props and edit prop <name>.
  Nothing in the library changes: timers, messages and props keep their ids and settings. A Settings page saved as the
  old page opens on Screens.
- One layout grammar for the operator window, so switching modes moves nothing. Show and Edit share the same left
  column (service and library, 300 pt), the same right column (Show's operator panel, Edit's inspector) and the same
  centre. The right column keeps its width when the mode or the Edit workspace changes (before, it was 261 pt in Show and
  301 pt in Edit), and the side columns hold their widths when the window resizes; the centre gives way. Show has a row
  under the top bar like Edit's workspace row (the service being run, and Customize, moved from the top bar), so the
  columns start at the same height in both modes. The top bar is the same in every mode: parts Show mode hides keep
  their place, and Edit's Macros and Schedule drawer buttons moved into its workspace row. The Design area's source list
  and its inspectors (looks, themes, lower thirds, canvases) take the service and inspector columns' widths (before,
  240 pt and 310 to 340 pt). On a window at least 1420 pt wide the Stream panel opens beside the right column, so the
  inspector or operator panel stays in use while streaming; on a narrower window it opens over the right column as
  before. Settings' page list takes the service column's width and every Settings page has the same header row, so
  pages start at the same height (the Settings window's smallest width is 1320 pt to keep room for the pages). Shared
  numbers live in `Columns` (UI/LayoutGrammar.swift); the bugfix suite checks widths and top edges across Show, Edit's
  workspaces, Design and the Stream panel.
- The menu keys follow ProPresenter 7's layout (Renewed Vision's public "Keyboard Shortcuts in ProPresenter" article)
  wherever this app has the same command, beyond the clear keys: Command N New Presentation, Shift Command N New
  Slide (the New slide sheet on the open presentation), Shift Command I Import, Control B Bible, Command L Show Live
  Presentation, Shift Command L Show Live Announcement, Option Command L Reveal in Library, Option Command 1 Configure
  Screens (Settings, Screens), Shift Command 1 Design (looks), Command 4 Edit Stage Layouts, Control S Show mode,
  Control E Edit mode, Control C Timers, Control M Messages, Control P Props, Shift Command S Stage, Control V Media
  Browser. Command 1 (outputs), Command M (Minimize) and the Edit menu already matched. One table (`KeyMap`) feeds the
  menus, Help and the self-tests.
- Moved because ProPresenter uses their keys: Search for a Song from Shift Command N to Control Command N, Show or
  Hide Service from Option Command 1 to Option Command S, Open Design in Separate Window from Shift Command L to
  Option Shift Command 1. The other older keys still work: Control Command 1 and 2 (Show, Edit), Command I (Import),
  Shift Command B (Bible), Option Command 2 (Media Browser). Stream (Control Command 3) and Setup in Settings
  (Control Command 4) keep their keys.
- New remote words for the new commands: open live [announcement], reveal in library.
- One transitions control. Transitions have one home, Edit, Design, Transitions: the show's words and media
  transitions with every kind and a preview, each screen's own, and a list of presentations that set their own (or
  whose slides do), each with Open and Follow the show. Its row in the Design list shows the words and media now.
  The slides' foot bar has one quick picker in Show and Edit: it shows the words and media transitions, and its
  popover sets Cut or Fade and the time for every screen or one, with a link to the Design page. The Edit-mode
  Transitions bar over the slides and the foot bar's separate Transitions button, screen menu and chips are gone.
  Settings, General shows what is set and links to Design. Show mode can lock or hide the quick picker (Customize
  Show mode, "Transitions"); it starts open. A presentation's and a slide's own stay in the slide editor, whose
  Transitions popover links to the Design page. Nothing in the library changed: older show files and presentations
  load with the same transitions. "edit transitions" (and "edit design transitions") opens the page from a remote or
  the connector; set_transition takes report to list every level without changing any.
- One component system, from the UX review's visual-consistency findings (item 8). Every colour, type size,
  radius and control height the app's own screens use is in `Signal` (`UI/Style.swift`); the older `Brand` names
  are gone and every view uses `Signal`. Slide themes, stage layouts and graphics are untouched.
  - Colour stays as it was: Refresh blue for the selection, the current tab, links and the one primary fill (Next
    included), teal for next up, red for on air, outputs off, recording and a timer over time, and the Go live
    button green while the stream is live, its colour now one named token (`Signal.live`).
  - Buttons: one primary per view, one outlined secondary (also the look of every plain button in the app's
    windows and sheets), a quiet text button and a link. The slanted uppercase primary is gone, and a sheet's
    default button is the primary.
  - Type: one scale of six sizes (10, 11, 12, 13, 15, 20), sentence case, no letter spacing; bold comes out
    semibold. Monospaced type is kept for numbers and timecode; statuses, addresses, key names and hints are in
    the sans.
  - Settings page names are in sentence case ("Video inputs", "Timers, messages and props"); the old names still
    open them.
  - Self-tests: the bugfix suite checks the type scale, that the selection and primary fill stay blue and that
    Go live is green while live. `CUESCREENS_VISUALTEST=<dir>` draws Show, Edit, Design, each Settings page and
    Stream to PNGs.
- Stream is a panel, not a mode, and GO LIVE opens it. One GO LIVE button is the last control at the far right of
  the top bar, in every mode, directly above the panel it opens (Settings and the clock now sit just left of it). It
  turns green with Live and the time while live (`Signal.live`), shows Rec, Stream failed and a
  scheduled Live in countdown as before, and a click opens or closes the Stream panel instead of a popover. The panel opens over
  the right column of Show or Edit, so the slides and monitors stay in view, and holds everything Stream mode had: the
  Live page (preview, Go live and End broadcast, Record, bitrate, dropped frames, destinations, graphics on the stream,
  stream sound, and a stream failure to dismiss), the Setup page (input and stream screen, destinations and keys,
  encoder, sound) and the recordings folder. The panel's Go live button does the going live and asks first (Stream
  mode's went live at once). The GO LIVE button beside the logo is gone, and Remote's icon is now a remote control, so
  the two never look alike. Closing the panel (GO LIVE again, the close button, Escape, Control-Command-3 or
  "stream close") leaves the stream and recording running. The mode switch has two modes, Show and Edit. Still the
  same: View > Stream on Control-Command-3 (now on every Mac; with streaming off the panel says how to turn it on);
  "stream", "stream live", "stream setup" and "broadcast" open the panel on that page; and Companion, MIDI and remote
  stream start, stop and toggle, still subject to Let remotes go live. A window last left in Stream mode opens in Show
  with the panel open. The connector's status shows whether the panel is open (`stream_panel`). From the UX review's
  "two modes and one Settings, with Stream as a panel".

### Fixed
- Self-test runs and test copies (any CUESCREENS_*TEST variable) run as accessory apps: no Dock icon, not in
  Command-Tab, and they never bring themselves forward over the operator's work. Screenshot tests still order their
  windows front without activating the app.
- The Stream panel shows its Live and Setup pages with streaming off on this Mac too, under a "Streaming is off on
  this Mac" line with Turn on, so every option can be seen and set first. Before, it showed only Turn on Stream,
  which hid every option on a Mac where streaming had not been turned on. Live and Setup are now tabs with the
  accent fill and outline on the page shown.
- A service item's Edit button in Show mode (and Edit on a slide's menu) switches to Edit mode and opens that item
  in the editor. Before, it opened the editor in place and stayed in Show, or only beeped with Edit slides locked.
- The Show and Edit switch marks the current mode with the accent fill and outline, and no longer keeps a focus
  ring on the segment last pressed, which read as the selected mode.
- Canvas videos honour the media's adjust (fit, fill, stretch, zoom, offsets, flips, colour), as canvas pictures
  already do. A canvas's own clip is now fitted, moved and coloured across the whole canvas inside its player (an
  `AVVideoComposition` the canvas's shape), so every screen on the canvas shows its slice of one adjusted picture;
  before, it ignored the adjust and filled the canvas. A main-layer video with a picture change on a canvas of
  another shape than the screen plays a muted mirror at the canvas's shape, kept at the media deck's time and rate
  (pauses, seeks, loops, holds) and let go a few seconds after the deck stops showing it; before, its 16:9 adjusted
  frame was filled across the canvas and cropped. A plain video, and any video on a canvas the screen's size, still
  plays straight from its own player or the deck's. The canvas's own clips still ignore trim and speed.
- The Claude connector inside the app (Add to Claude) fell behind: `make_app.sh` packaged it only when no
  `Connector/CueScreens.mcpb` was there, so an old one rode along with every later build, and its manifest's tools
  list was written by hand (21 tools, six of them since moved under setup_tools, against 39 the app serves). Every app
  build now packages a fresh connector: the relay just built, and a manifest whose tools come from the app itself
  (`CueScreens --connector-tools`, the first sentence of each served description) and whose version is the app's.
  `Tools/check_mcpb.sh` fails the build if the packaged tools or version differ from the app's or the relay isn't the
  one just built (same Mach-O UUIDs), and the self-tests check the packaged manifest too. Settings, Connections shows
  "Out of date" with an Update in Claude button when the connector Claude installed lists other tools or another
  version. `build_release.sh` now signs the connector's relay through `make_app.sh`.

### Added
- A one-time strip under the top bar says the clear keys now match ProPresenter 7 (F5 clears audio, F6 messages
  where it used to go to the logo, F7 announcements, F12 the logo). Every key lists them all from the app's one key
  map; Got it hides the strip on this Mac for good.
- Show mode's Messages and Timers tabs make a new message or timer in place: New message takes a name and the text
  (words in {braces} are the blanks), New timer a name and a countdown's minutes, the time to count to, or count up.
  The rest (a message's look, a timer's cues) keeps Edit's defaults, a link away. Hidden while the Show profile locks
  the tab.
- The connector can change Let remotes go live (set_object setting remote, or control, with allowRemoteGoLive).
  Turning it on asks the operator first; turning it off doesn't. The connector's own stream start still asks too.
- Help, Remote Commands (also Help's second tab, "help remote commands", and links in Settings, Control): how to
  connect Companion's ProPresenter module and the other ways in, with this library's ports; every text command a
  remote can send, in the words on the buttons, with its F-key and the older words that still work; and the
  Presentation API requests the app answers. Click a command to copy it. The self-tests run every example through
  the command parser and every listed API request against the app, so the page never lists a word that doesn't work.
- A remote indicator in the top bar: grey while a remote could connect, green while one is connected (Companion keeps
  the Presentation API's status stream open) or sent a command in the last two minutes, a flash as each command
  arrives, amber when one was refused or not understood (the command lists say which: ok, refused or unknown). A click lists who is connected per service and the last
  commands. Presentation API requests now show as last commands too.
- Let remotes go live (Settings, Control, Network), off by default: "go live", "stream start" and a stream toggle
  from TCP, UDP, OSC, HTTP or RossTalk are refused with a reason (TCP answers "ERR going live from a remote is off",
  HTTP 403) until the operator turns it on. Ending the stream always works; macros and triggers set up on this Mac,
  and the Presentation API (which never reached the stream), are unchanged.
- Remote words that match the buttons: props <name> (prop, overlay, overlays still work), looks, macros, timers,
  section <name> (group still works), stage message <text> (stage <text> still works). Also settings [page],
  help [remote commands] and edit macro <name>, for remotes and the connector. The connector's get_object setting
  remote returns the reference and the remotes' state.

- From the upstream project: a shape's box can show a website (Add > Website, or Fill with > A website…, then the
  address in the inspector or the shape bar), and stage layouts have a Website item. A hidden browser draws the page
  and its picture is refreshed about once a second. The page loads only on the live screens and outputs (editors and
  thumbnails show a stand-in), plays no sound by itself, keeps no cookies, takes http and https addresses only, and
  its window never takes the keyboard. Websites stay out of the media bin.
- From the upstream project: the Figtree typeface ships with the app (SIL Open Font License 1.1, in
  Resources/Fonts with its licence; see NOTICE), so the UI, themes and graphics no longer fall back to the system
  font on a Mac without it installed.
- Show mode has an operator panel on the right: the screens strip on top (one tile per output, "N on", a screen
  picker), the meters, then tabs for Messages, Timers, Stage, Props and Macros. A tab with something on air carries a
  red dot. Messages fill their blanks in place with a live preview (typed text bold, empty blanks marked) and go up
  with one Show press, saying which screens they reach; a showing message offers Hide (F6) and Update text. Timers
  show their kind, a progress bar, the big value, Start or Pause, Reset and +1 min, and which stage layouts show them.
  Stage sends a stage message or a quick phrase and picks each stage screen's layout. Props list every prop with its
  thumbnail and a Show or Hide button; Clear props (F4) always works. The connector reaches each tab with
  "show messages|timers|stage|props|macros"; "timer add 1" now banks the minute the same way +1 min does.
- Edit mode has a second row under the toolbar with four workspaces: Slides, Design, Macros, and Timers and messages,
  plus "Open in separate window" (Shift-Command-L). Design holds Looks, Themes, Stage layouts, Lower thirds and
  Canvases in one sidebar, can move to its own window and back, and marks the look on air. A presentation's theme is
  a link in the editor header and the slide panel; following it opens the theme in Design with a Back button to the
  presentation and a note when the theme is on air. The connector reaches these with "edit slides|design|macros|timers
  and messages" and "edit design <section>|window|back".
- Bible versions beyond the built-in KJV. Bible > Versions listed the versions a public GitHub repository published
  (since removed: versions now come from the church's own ProPresenter Bibles), downloaded one and converted it from
  book, chapter and verse JSON to the app's own Bible format.
  Versions are kept in the library's Bibles folder, so app updates leave them alone, and can be removed there. A
  download is checked as a whole Bible before it is kept, so a failed or cut-off one leaves nothing behind. Import a
  file adds a Bible the church has (the app's format or book, chapter and verse JSON), for versions under copyright.
  A version not known to be public domain asks for the publisher's permission first and is never installed by the
  connector. A version's copyright line (filled in for NIV, ESV, NLT and others on import, editable under Credit) is
  shown small at the foot of its slides.
- Parallel scripture: the Bible panel picks the version and, with Side by side, up to four versions shown together.
  Each slide holds the same whole verses in every version, a column each with its abbreviation above and the
  reference below ("John 3:16 (KJV / WEB)"); a verse too long for a column is cut into the same number of pieces in
  each. The columns follow the theme's text box and type. A lower third (and a look theme with a short box) shows the
  first version only, with "John 3:16 KJV", since side by side won't fit a bar; a look theme with a full-height box
  keeps the columns. A verse a version leaves out (Luke 17:36 in the WEB, Matthew 17:21 in most modern translations) is said so when looked up
  alone, and left out of that version's column.
- The connector's bible tool takes version or versions, and lists installed and downloadable versions, installs
  one and removes one (the operator is asked). Text commands take versions too: "bible kjv/web John 3:16".
- Pictures and videos dropped on the service list, from the media bin or from Finder, go in where they are dropped,
  each as a one-slide presentation (Other, the Worship Lyrics theme, no words, the file behind the slide) named
  after the file, so the slide can carry lighting cues. A video plays once and holds its last frame and fires the
  "Lights: Video" macro when the library has one; a picture is shown whole. Files from Finder also land in the
  media bin. A presentation dragged from the Library now goes in at the drop place too, not always at the end.
- The same for the connector and MeTube: a picture or video given to create_playlist, update_playlist or
  edit_playlist, or a MeTube download added to a playlist, goes into the service as that one-slide presentation,
  never a bare media item. update_playlist keeps the slide already made for a file instead of making another.
- Recording and streaming controls: one broadcast button at the left end of the top bar, under the window buttons,
  in every mode. It shows GO LIVE, green LIVE and the time live, a red dot with REC and the recording's time, green
  LIVE with a REC badge while both run, or STREAM FAILED (with the REC badge if the recording goes on). A click opens
  one popover to go live or end the stream, start or stop the recording, or dismiss a failure; each asks there
  first. A stream that stops by itself shows ffmpeg's reason until it goes live again or is dismissed. The Record
  tab and the remotes still start and stop each on its own.
- Record when streaming (Settings, Library and Backups, beside the recordings folder): going live starts a recording
  and ending the stream stops it. A recording already running when the stream starts is left alone. If the stream
  fails, the recording it started keeps going until the stream is ended or the recording stopped.
- Recording quality, its own setting apart from the stream's: High (1080p, 20 Mbps), Standard (1080p, 12 Mbps, as
  before) or Small (720p, 5 Mbps), each H.264 with AAC sound, with the file size an hour shown.
- Scheduled going live: a weekday and time to go live (Sunday 10:25), ending after a number of minutes or at a
  time, edited in Settings, Library and Backups, with a button that adds one five minutes before each service time.
  At the time the stream goes live to the saved destination, and the recording follows through Record when
  streaming. A few minutes before (Warn 2 minutes before, 1 to 15), a bar under the top bar counts down ("Going live
  in 1:45") with Cancel, which skips that one time, and Go live now; the top bar's button shows LIVE IN and the time
  left. When going live couldn't work (no ffmpeg, no stream key, no destination) the bar says why and nothing is
  tried. A stream already live at the start is left alone, and only a stream the schedule started is ended at the
  end; one the operator started by hand never is. A scheduled stream that fails shows STREAM FAILED and is tried
  three more times, 20 seconds apart, then left failed. The next go-live shows in By the clock and the Record tab.
  Stored in the show as `goLiveSchedule`. This replaces the scheduled recordings of the earlier unreleased build: a
  saved `recordSchedule` is dropped on loading rather than turned into going live.
- Record and stream actions (Start, Stop or Toggle recording; Go live, End or Toggle the stream) for slides,
  macros and triggers, so a slide or the first announcement of a loop can start recording. A trigger in Settings,
  Automation and Control can now change its action ("Change action"), so a MIDI note or CC can start recording.
- Text, OSC and HTTP commands: `record on|off|toggle` (also `rec`, `start recording`, `stop recording`), and
  `stream start|stop|toggle` (also `go live`, `end stream`); OSC `/record/on`, `/record/off`, `/record/toggle`,
  `/stream/start`, `/stream/stop`, `/stream/toggle`. `stream on|off` still turns Broadcast mode on and off.
- Presentation API: `GET /v1/capture/start` and `/v1/capture/stop` start and stop the recording, and
  `/v1/capture/status` reports it (active and its length, or an error), as ProPresenter's published OpenAPI document
  describes capture. They never start or end the stream.
- Connector: the broadcast tool takes `record_with_stream`, `record_quality`, `recordings_folder`, `schedule`,
  `schedule_from_service_times`, `warning_minutes` and `record_toggle`, and its status reports them, who started
  the recording and the stream, the next go-live, and any countdown or skipped go-live; settings `recording` (this
  Mac's options) and `goLiveSchedule` through get_object and set_object. Claude adding or moving a go-live time needs
  the operator's yes, as going live does; the live tool's `record` and `stream` commands. Going live from the live tool asks the operator, as
  stream_start does, and Claude adding a slide action or macro that goes live needs the operator's yes.
- With no recordings folder chosen, a library on an external drive that has a Movies folder at its top records there
  (/Volumes/External/Movies for a library in /Volumes/External), instead of the Mac's own Movies folder.

- A prop can show a live camera, NDI source or app window: a picture-in-picture over the stream. A media element
  whose media is a camera, NDI source or window plays live in its box on screens, the main window's previews and
  the video outputs (NDI and Blackmagic frames), through the same feeds object fills use, so a camera already on
  the video input layer is not opened twice. Thumbnails and editors show a labelled stand-in. Make one from Make
  Prop on an item in "Cameras and inputs" (or a drop on the Overlays panel), from the Media menu's new "Cameras
  and inputs" section in the prop and slide object editors, or with make_prop (`camera USB Video 2`, `ndi ...`,
  `window ...`, or a bin item). A prop made from a live source is 640x360 in the bottom-right corner, 48 px in,
  with 16 px rounded corners and a 3 px white border; make_prop takes an optional `box` to place it elsewhere.
  Placed media's border is now drawn over the media rather than under it, so it shows; the object inspector has
  a Border control for pictures, videos and live sources.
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

- Show mode lists the overlays under the macros in its operator panel (the drawer is now "Macros and overlays"),
  with the same tiles as Edit mode's Overlays tab: a click shows or hides a prop, one that is up is lit and marked
  ON, and the collection picker appears when there are prop collections. The group folds like a macro group, and
  its header (and the drawer's, when shut) counts the overlays that are up. The Overlays gate in Customize Show
  mode now governs it, so it is open as standard (it had no effect in Show mode before) and a church can still
  lock it or hide it; locking the macros leaves the overlays working.
- Make Prop: any picture or video in the media browser (the media bin, a collection or a folder) becomes an overlay
  in one step, from its menu or by dropping it on the Overlays panel's drop zone (into the collection shown). The prop
  is named after the file and holds one media element: a 16:9 file, or one larger than the 1920x1080 canvas, fills
  the canvas fitted to its own shape; a smaller one keeps its own pixel size, centred. Pictures keep their
  transparency; videos are muted and loop. It is then an ordinary prop, moved and sized in Settings > Overlays and
  toggled from the Overlays panel.
- Assistant and connector: make_prop does the same from a media bin item or a file path, optionally into a prop
  collection. It makes the prop without showing it.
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
- The library's + menu starts with Search for a song… and Paste song lyrics…, the playlists + menu with Search for a
  song…, and the Songs heading's + searches. Every way in brings the main window to the front (reopening it if it was
  closed, or out of the Dock) and makes the app active before the sheet opens, and the sheet takes the keyboard with
  the search box focused. Before, opened while another app's window was in front, the sheet hung off a main window
  that stayed behind it, and with the main window closed nothing appeared.
- `CUESCREENS_BRIDGE_FILE=<path>` on the app and on `cuescreens-mcp`: a test copy serves the Claude connector
  through its own bridge file, leaving the installed app's connector alone.
- Assistant and connector: `search_lyrics`, and `lyrics_match` / `lyrics` / `lines_per_slide` / `duplicate` on
  `create_presentation`. Claude sees each match's first line and planned sections, never the whole lyric.
- Stage designs and Stage NDI outputs support portrait 1080 × 1920 at 30 fps. Convert an existing design
  with its Canvas picker, then select the matching NDI format in Settings, Video Outputs.
- Camera formats: each camera runs at the best it offers up to 1080p60 (largest size up to 1920 by 1080, then the
  fastest rate up to 60), set on the device's format and frame duration. Settings, Video Inputs (and Setup, Video in)
  picks another size and rate per camera, kept on this Mac. Capture used to ask for a 1080p preset and leave the
  rate to the camera, which ran USB webcams at 30.
- Camera tiles in stage layouts: a Camera item shows a chosen camera live, so a Multiview can show two webcams beside
  the Projector and Stream screens. On NDI and DeckLink stage outputs the camera's frames are laid in every frame.
  Also in get_object and set_object (cameraID).
- Record and stream sound channels: a stereo pair or mono channels from any of the input's channels (13 and 14 of
  an XR18's 18), saved with the input, in the Record tool, Settings, Audio and Stream setup. The recording and the
  ffmpeg stream both take them. The broadcast tool sets them (audio_channels) and its status lists each input's
  channel count, the cameras and their formats, and the recordings folder.
- Recordings folder: Settings, Library and Backups chooses where recordings go (Movies/Churchfront Screens by
  default). A chosen folder that isn't there when recording starts is asked about, as the library is, and is never
  made again on this Mac's disk in its place.

- Video from a link: the app sends a link to the church's own MeTube server, waits for the download and brings the
  file into the library's Media folder. Media, +, Video from a link, or the `metube` tool for Claude, which can also
  add the video to a playlist. Off until a MeTube address is set in Settings, General, MeTube.
- `Tools/dev/metube_mock.py` and `Tools/dev/metube_test.sh` check it against a stand-in server. The bugfix self-tests check
  that the `metube` tool is listed beside `search_lyrics`, that link and address checks hold, and that a downloaded
  file is ordinary video for the media layer, not a source on the video input layer.

### Changed
- One home per setting. Settings holds everything set up per Mac, in this order: Screens (with a Ports tab, Setup's
  patch bay), Video Inputs (Setup's Video in), Audio (Setup's Audio), Control (MIDI and Network tabs, Setup's pages),
  Sync and Timecode, Connections, Library and Backups, General, then Timers, Messages, Props. Setup is no longer a
  mode: Control-Command-4 ("Setup in Settings"), "setup <page>", a saved Setup mode and every old link open the
  Settings page that holds it. The Screen Setup window is gone; the toolbar's Screens button and the screen
  inspector's "Patch in Settings" open Settings, Screens. The audio browser's output menu and the mixer's output,
  guide input and record input menus now name the device and open Settings, Audio (listening for the guide is still
  switched in the mixer). The Settings window is a little wider, and the Audio page's meters give up width first,
  so the Network, Ports and Audio pages fit it at its narrowest.
- One macro editor, Edit mode's Macros workspace. Settings' Macros page and the macro sheet from the Macros tab are
  gone; their links (the pencil on a macro, New macro, the Macros row in Settings) open the editor on that macro.

- The Show profile can lock Messages, Timers, Stage, Props and Macros but no longer hides them: a locked tab stays
  visible, greyed, with a note saying why, so an operator can see what is on air. A profile saved with one of them
  hidden reads as locked. The Standard profile now opens Timers and Macros in Show mode.
- Looks and Canvases left the Edit sidebar and the Settings window for Design; the sidebar keeps Service and Library.
  The Inspector's Macros and Tools tabs are now the Macros, and Timers and messages, workspaces.
- The clear keys follow ProPresenter 7's layout, from Renewed Vision's public "Keyboard Shortcuts in ProPresenter"
  article: F1 Clear all, F2 Slide, F3 Media, F4 Props, F5 Audio (fades the music, new as a key), F6 Messages, F7
  Announcements, F12 Clear to logo. F5 used to clear messages and F6 cleared to the logo, so an operator dropping a
  message sent every screen to the logo. Each clear button in the top bar prints its key, the Live menu lists every
  clear with its key, and the Help window and Settings, General list the new map.
- Clear all and Clear to logo never take the video input layer (a camera or NDI source) down, from any key, button,
  menu, macro or command: operators keep the camera up through Clear All, as ProPresenter churches set theirs. The
  show setting that let them (clearAllClearsVideoInput) is gone; a library saved with it on still opens, and the
  layer's own clear (Clear video input, "clear input") still takes it down.
- Program and Next show by default. While the outputs are off (Command 1 or the Outputs switch), a red "Outputs off"
  banner runs across the main window, with a button to turn them back on where Show mode allows it.
- Show mode's standard locks the Look menu and the Outputs switch in place instead of hiding them, so the top bar
  has the same controls in every mode and the look and the outputs are always in sight.
- Command M is the Mac's Minimize again. Control Command 1 to 4 still switch Show, Edit, Stream and Setup.
- Settings, Looks, Themes and Stage opens that window straight away (the page that only held a button to it is
  gone), and the window has that one name everywhere, the Look menu and Edit, Looks included.
- Show mode's macros drawer is open by default and called "Macros (1–9)".
- Words: Overlays are called Props everywhere on screen (the commands still take "overlay" and "overlays", so
  Companion and Stream Deck buttons keep working); "By the clock" is Schedule (the "edit clock" and "show clock"
  commands also take "schedule"); the sidebar's Churchfront Cues switch is labelled Cue list; shorter text in the
  slide and macro inspectors ("Actions", "Auto-advance after", "Stays lit while active", "Run now (goes live)"),
  the Show mode customizer banner, the Next button's tooltip, Edit, Looks, Setup, Video out and the Stream footer.
- Test copies: any CUESCREENS_*TEST variable keeps the control services and the connector bridge off, not only the
  ones on a fixed list.
- The top bar check runs at the window's smallest width (1180) in both Show and Edit mode, in place of a fixed 900
  that only Show mode ever met.
- From the upstream project: the application name is shared across the operator window, remote, connector, API and
  output labels (`AppIdentity.name`), and every lookup of the operator window uses the test-copy-aware title.
- From the upstream project: presentations are looked up by id through an index rather than a scan of the library.
- From the upstream project: the Screen Setup window grows no wider than its page.
- The section keys follow ProPresenter's default group hotkeys, so an operator trained there presses the same keys:
  A S D F G H go to Verse 1 to 6, C X Z to Chorus 1 to 3, B N M to Bridge 1 to 3, P Pre-Chorus, T Tag, I Intro,
  E Ending, O Outro. Each key finds one exact section: a plain Verse, Chorus or Bridge counts as number 1, names
  match without regard to case, spaces or hyphens ("PreChorus", "Pre Chorus"), and "Final Chorus" or "Chorus 2"
  is never C. It goes to the next place that section starts after the live slide, else its first; a section the
  song lacks does nothing. V (any verse) is gone: ProPresenter has no such key. Help and Settings list the new keys.
- The live stream is encoded in the app: each frame goes to the Mac's hardware H.264 encoder (VideoToolbox) and the
  sound to AAC, muxed as FLV, and ffmpeg only passes that on to the server unchanged (`-c copy`). Raw 1080p frames
  piped into ffmpeg (about 250 MB a second) got about 10 different frames a second through; the stream now carries
  all 30. When ffmpeg or the server falls behind, frames are dropped before encoding and the picture picks up on a
  key frame, rather than queueing.
- Recording and stream sound is read through Core Audio's HAL input unit (every channel of the device, the chosen two
  kept) instead of AVFoundation's capture, and the stream's sound comes from that same capture instead of ffmpeg's
  own. ffmpeg's capture of an XR18's 18 channels lost samples (crackle) and stalled its picture with it. A 44.1 kHz
  input is resampled to 48 kHz for the stream. With no sound input, or one that sends nothing for a second, the
  stream carries silence so it keeps a sound track.
- Connector: the broadcast tool's `destination` sets where going live sends in Broadcast mode too, and status adds
  `stream_to` (the servers, never the key) or `cant_stream`, `broadcast_mode`, and while streaming `stream_stats`
  (frames in, encoded, dropped, out_kbps, hardware encoder) and `audio_running` (rate, seconds read, failed reads,
  peak dB). The log names the server a stream goes to.
- Presentation API: `GET /v1/presentation/focused` answers the focused presentation's id (uuid, name, index),
  as documented, instead of the whole presentation; `presentation/active` includes each group's and slide's uuid.
- CLAUDE.md: song search may fetch lyrics from public web sources with documented APIs; open-source code may be
  read for its approach with attribution, never copied (this app is Apache-2.0).
- Each camera has one capture session, shared by everything that shows it (the media layer, canvases, object fills,
  stage tiles), and several cameras run at once. A camera a canvas plays on its own (the stream's input) now runs.
- Two cameras with the same name are numbered ("USB Video", "USB Video 2").
- Self-test runs use their own keychain entries, so they never wait on a prompt for this Mac's saved keys.

### Fixed
- A screen on a canvas that follows the main media layer now honours the picture's own adjust (fit, fill, stretch,
  zoom, offsets, flips, brightness, contrast, saturation, blur). It always filled the canvas before, so a portrait
  picture set to Fit showed whole on a screen with no canvas but cropped on one on a canvas. The adjust is laid
  across the whole canvas, so on a canvas the screen's size the picture looks exactly as it does with no canvas, and
  on a canvas across several screens it fits (or zooms, or moves) across all of them as one picture. Both the screen
  windows and the frame outputs (Blackmagic, NDI, the recorder) take this path. Videos from the media layer already
  carried their adjust and are unchanged; a video's adjust is still worked out at 16:9, so on a canvas of another
  shape the adjusted 16:9 frame then fills the canvas, cropped.
- The theme editor in the Looks, Themes and Stage window was cut off on its left at the window's default size: the
  preview picker now folds into a menu when its five segments don't fit. The Font menu names the default face
  ("Figtree (default)") or a font this Mac lacks ("(not on this Mac)") instead of showing blank.
- Network errors read in plain words ("Port 57134 is in use by another app. Choose another port, or quit the app
  using it.") in place of the system's NWError text, in Settings, the Sync listener and the control log.
- Setup, Video out said "Hardware: 1 card" above "No Blackmagic card found" with no card connected; it says 0 cards.
- Removed views that nothing showed: EditTabsBar, MacrosWorkspace, ModesEditorSheet, ModeSummary, ThemesSettings,
  StageSettings and LooksSettings.
- From the upstream project: two stage screens with the same name no longer crash the app when the assistant reads
  what's live.
- From the upstream project: a countdown timer set to a huge number of minutes no longer crashes the app when its
  time is shown.
- From the upstream project: the assistant can add a macro, overlay or other object with its own id written in
  lower case. It was refused with "it doesn't fit the stored shape", and an id already taken got that message
  instead of saying the id exists.
- From the upstream project: stage layout items no longer jitter while dragged, and deleting one no longer crashes
  the app (the inspector read an item that was already gone). A drag now shows where the item goes and changes the
  layout once, when it ends.
- From the upstream project: display tiles stay inside their place in Devices.
- From the upstream project: a single click on a song's name in the Library selects it; a double-click renames it.
- From the upstream project: the Settings macros page starts below the title bar, so its search field shows.
- Dragging an item from the media bin onto the service list (or any place that takes files) quit the app. The
  drag offered the item as a file URL but could only read one, never give one out, and CoreTransferable stops the
  app when asked for data a type can't export. Media items now hand out their file, and other commands decline.
- A multiview's screen tile on NDI (or DeckLink) didn't show what that screen sends: the camera on the video input
  layer was missing under the words, so remote operators couldn't tell which camera was live. Video on the media
  layer, a screen's canvas slice, placed videos and live props were left out or wrong the same way, because the
  output drew the tile's screen as words and pictures only, once a second. Each screen tile is now that screen's
  own compositor, the one its outputs use, laid in frame by frame, so the tile matches the stream exactly. Items
  placed over a tile (a label, a clock) still draw over it. Screens nest as on the displays: never a tile of its own
  screen, and at most two deep.
- A picture placed on a slide shows whole, letterboxed in its box, instead of filling the box and cropping what
  spills over. New pictures start as Fit wherever they are added: Insert in the editor and the object inspector, an
  imported picture or PDF deck, the connector's place_media (which now takes scaling) and set_object (a new media
  element given no `media.adjust`). Pictures already on slides keep what they have; set `media.adjust.scaling` to
  `"fit"` (or adjust_media with placed and scaling fit) to letterbox one. The object inspector gains a Fit, Fill,
  Stretch choice for a placed picture or video. Media dropped into a service as a slide fits through the same helper.
- A slide that is only a picture (one placed picture, no words, no shapes) showed nothing on a screen whose look
  sets its own theme (the Projector) or a lower third (the stream): those looks keep only a slide's words. Such a
  slide is now media: going live, it plays its picture on the media layer, whole and fitted to the screen, on every
  screen whose look includes the media layer, in that layer's place (over the video input, under the words), and
  leaves the slide layer and any lower third empty. A screen whose look leaves out the media layer doesn't show it.
  The next slide takes it off unless that slide brings media of its own, and Clear media takes it off. Slides with
  words, songs and Bible verses are unchanged, lower thirds included.
- A stream that had been stopped and started again was ended about ten seconds later by the old stream's ffmpeg
  exiting: each stream now has its own number, and only the stream running now can be failed. A stream ended on
  purpose never reports a failure.
- The stream went to YouTube although Custom RTMP was picked: in Broadcast mode the destinations list started as
  YouTube and the connector's `destination` set only the other mode's choice. The list now starts from the
  destination last picked, and `destination` sets both.
- A stream whose server stopped reading (the connection left half closed) showed as live while sending nothing;
  after 20 seconds with nothing taken it now stops and shows STREAM FAILED with the reason.
- Ending the stream could leave ffmpeg running and still sending to the server: it held its own input open so never
  saw it end, the silent or live sound kept going, and the stop that should have followed waited behind a stuck
  frame. ffmpeg now sees its input end and stops with the picture (`-shortest`), and is told to stop after 3 seconds
  and made to after 6 whatever else is happening.
- A copy of the app made for testing (another bundle id, `swift run`, or any CUESCREENS_*TEST run) never reads the
  installed app's keychain entries, so it can't find the saved stream key, and it goes live only to an address on
  this Mac (127.0.0.1, localhost, ::1); any other destination is refused with the reason, in the Record tab and in a
  scheduled go-live's warning. It also stays off the connector's usual bridge file and, built with its own bundle id
  (`BUNDLE_ID=... Tools/make_app.sh`), uses its own screens engine folder and shows TEST COPY in its top bar and
  window title.
- ffmpeg stopping while frames were still being sent to it could end the whole app (SIGPIPE); the app now ignores
  SIGPIPE and the stream's pipe reports the error instead, so the stream shows as failed.
- In a narrow window the top bar no longer runs off both edges: its two ends keep their size and the middle gives
  way, the layer clears dropping their labels, then folding into one menu, then being cut on the right.
- Two recordings started in the same second (a stop and start, or a schedule meeting a button) no longer fail with
  "Cannot Save": the second file gets " 2" after its name.
- Media with see-through parts (a logo PNG on a transparent background, a solid colour with alpha, a picture fitted
  with bars) no longer hides the video input: the camera or NDI source shows through the transparent parts, on the
  screens, the Outputs previews and the Blackmagic and NDI outputs, and get_now's `video_input.showing_on` lists
  those screens. Solid media (photos, JPGs, videos) still covers it. A logo fading in or out over the camera
  fades just the logo; the camera stays whole underneath.
- Self-test 242 (a stage output holds its camera tile's camera) failed when the debug build's saved settings had
  Show mode on: the main window's live preview of the stage screen holds the camera too. It now counts the output's
  own hold, and checks nothing still holds the camera once the screen is gone.
- The media bin's Show filter on Video hid cameras and NDI sources, so Cameras and inputs looked empty. Live inputs
  count as video, and Cameras and inputs isn't filtered.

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
