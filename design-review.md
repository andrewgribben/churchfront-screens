# Show › Cameras card: design review (#116)

Reviewed with the pinned skills on the card in every state, before (main 55585c1) and after:
taste-skill @12af471 (app-screen route, `references/app-screens.md`) and platform-design-skills macOS @38dad6e.
The shots draw the card on its own at the right column's width (`CUESCREENS_SHOWCAMERACARDSHOTSTEST`), so the camera
picture is black (a video layer); `live-window/` has the real window with a pretend camera's picture.

## Owner's review of the installed card (owner-7)
| Finding | Fix |
| --- | --- |
| "Follow a person" caption over the buttons | Removed. One person mark leads the shot row; the buttons' tooltips say what they do. |
| "Stopped following: no one was found in its picture." in yellow under the card | "No one found" in the header state slot, full sentence in its tooltip, cleared after 6 s. Every stop and refusal works the same way; a stop by the lit button says nothing (the button going dark says it). |
| "At Preset 1" | "At 1", or the preset's name. "Going to 1" likewise. |
| Current preset barely highlighted | Lit in the strong selection colour (accentStrong fill, dark text), like the lit shot toggle. No preset is lit while the camera follows someone, since it has left the preset. |
| Number buttons and shot buttons differ | One height (28), one type size (12.5 medium), one style. |

## taste-skill, app-screen route
| Check | Before | After |
| --- | --- | --- |
| Colour on data, status and one selected state | Selected states drawn as a faint wash, nearly invisible | One strong selected state per card (the preset or the shot, never both) |
| Controls in a row share one height (§8.3) | 26 and 28 | 28 throughout |
| Icons: one plain icon where it helps, not repeated in peer boxes (§13) | — | First pass put an icon in each of Close, Waist and Full; replaced by one 14px mark leading the row |
| Error inside the block, one sentence (§11) | A sentence under the card that stayed for two minutes | Short state in the header, sentence in the tooltip, clears itself |
| Small labels | A caption label above the buttons | None |
| Not answering | "Not answering: check its address, that it is switched on, and the network cable." wrapped in the header | "Not answering", the advice in the tooltip |

## macOS HIG
| Rule | Finding | Fix |
| --- | --- | --- |
| 6.1 Hover states | The picture, now clickable, had no hover | Its edge brightens under the pointer |
| 6.2 Right-click menus | The picture had no context menu | Put Camera 1 on Air (disabled without a switch macro), Stop Following while following |
| 11.1 VoiceOver labels | — | The picture is a button "Camera 1 picture" with the action "Put on air"; the lit shot has the selected trait; the row mark is hidden from VoiceOver |
| 7.5 Feedback matches the cost | A stop showed as a long warning sentence | A short inline state that clears |
| 3.3 Segmented control | Close/Waist/Full behave as a picker that can be off | Kept as toggle buttons, as the owner asked (a segmented control can't be turned off) |

Left as is: the practice state shows the card as usual with the shot toggles greyed and their tooltip saying why;
the app's practice banner already says practice is on.
