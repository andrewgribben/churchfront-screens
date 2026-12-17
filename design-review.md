# Camera screens: design review, issue #112

Screens reviewed: Edit › Cameras (camera picked, preset picked), Show › Cameras, camera setup column, switch macro
picker. Taken from a test copy (Churchfront Screens CamUX Test) on a copy of the library, with the real cameras'
pictures. `before/` holds the screens on main (bb1de63) and the owner's three screenshots; `after/` the same screens
on this branch.

Reviews used, pinned:
- taste-skill, app-screen route: github.com/Leonxlnx/taste-skill @ 12af471f, `skills/taste-skill/SKILL.md`
  (review of an existing screen: critique the before, list findings) and `references/app-screens.md`
  (2.7 the check, 7 tables and lists, 8 forms and settings, 13 house rules).
- macos-design-guidelines: github.com/ehmo/platform-design-skills @ 38dad6e1, `skills/macos/SKILL.md`.

The taste-skill's `inspect.mjs` and `lint.mjs` measure web pages; these are native SwiftUI screens, so its checks were
applied by reading the screenshots against its written rules.

## taste-skill (app-screen route)

| # | Finding on the before screens | Rule | Change |
|---|---|---|---|
| T1 | A grey 11px explanatory caption under nearly every field and control (address, video input, picture, travel time, preset name, time to get there, the picture, the controls box). | 8.1 fields: label above the field; 13: small labels only above values. Owner: no captions. | Captions removed; each field is a label over its control and the explanation is its tooltip. |
| T2 | The same fact printed several times: preset number in the tile, in the title ("Preset 1"), in a tag ("Joystick 1") and in a subline ("Preset 1 · saved on…"). | 2.7 q4: every fact that appears twice; 7.6 one status mark per row. | Title is the name or else the number; tag says Joystick; the subline is gone (where it was saved is the row's tooltip); the empty tile shows a faint camera glyph, not the number again. |
| T3 | The result line ("Camera 2 is going to preset 2.") shows twice: under the list and in the right column. | 2.7 q4. | Shown once: beside the picked preset's buttons, or under the list when none is picked. |
| T4 | "9 presets on the camera" in setup repeats the list's count. | 2.7 q4. | Removed. |
| T5 | Show › Cameras: "Presets and camera setup in Edit mode…" is grey caption text that is really a button. | 7.8: an action is a visible ghost button or ink text action, never muted grey text. | A small bordered button, Camera setup. |
| T6 | Show › Cameras: the picture, the thing the operator checks, is a 112-wide thumbnail; preset buttons are 32px full-width pills each saying "Preset N". | 2.7 q1: the screen's question answered by its biggest thing; 8.3 control heights. | Picture across the card at 16:9; presets are 26px buttons, as many to a row as fit, saying the number or name. |
| T7 | Practice switch label is a sentence ("Practice: don't send anything to the cameras"). | 13: labels are labels. | Practice; the sentence is its tooltip. |
| T8 | "Read from the camera" a text link in the list header beside the column title. | 7.8. | Refresh icon button with a tooltip and VoiceOver label. |
| T9 | Picked preset in the right column shows a large empty tile with "1" and a note saying there is no picture. | 11: empty states; 14: a tidy template is not substance. | The picture shows only when there is one (its date is the tooltip). |
| T10 | Selection colour and on-air red. | 9.3 colour on status. | Kept (owner preference): strong accent fill and 1.5pt ring on the picked camera and preset; red only for On air. |

After: re-read against the same questions. No captions remain on the camera screens except state that changes
(Connected / Not connected, the preset row's "Not on the camera" warning, Practice's own panel while it is on).

## macOS Human Interface Guidelines (ehmo/platform-design-skills, macos)

| # | Finding on the before screens | Rule | Change |
|---|---|---|---|
| M1 | Preset rows had no hover state. | 6.1 Hover states. | Rows lighten on hover. |
| M2 | Preset rows had no right-click menu. | 6.2 Context menus. | Go (a click already shows its settings). |
| M3 | Picking a preset row only worked with a pointer tap (no accessibility press; Full Keyboard Access and VoiceOver couldn't pick it). | 11.1 / 11.2 Full keyboard access. | The row's default accessibility action picks it. |
| M4 | Explanations as static text under controls. | 9.6 consistent layout; help tags (tooltips) carry help on the Mac. | Tooltips (`.help`). |
| M5 | Show preset buttons sized like touch targets. | Anti-pattern 4: large touch-sized targets. | 26pt compact buttons. |
| M6 | Long button titles ("Save this position as a preset…", "Save over with where it is now…", "Delete this preset…", "Go to it now"). | 1.6 stable, short command names. | Save as preset…, Save over…, Delete…, Go. |
| M7 | Switch macro picker reads "The Camera 1 macro" for every item and a long first choice. | Menus list commands and items by name. | Plain macro names, "Video input only" first, a separator after it. |

Not changed (outside these screens or a larger change): the app-wide window chrome, toolbar customisation and
sidebar style (rules 2–4) belong to the whole app, not the camera tabs.

## After code review

- The keys the picture takes, the login sheet's Keychain note, the save sheet's joystick note and the empty picture's
  no-address note are tooltips now, not captions.
- A long Show › Cameras state line shows in full as its tooltip.
- Preset pictures are kept as the camera sent them and turned when shown, so switching Upside down turns old pictures too.
- The right-click menu has Go only.
- A picture with no saved date has no tooltip.

The `after/` screenshots were retaken on this build.
