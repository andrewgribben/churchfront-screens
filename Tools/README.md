# Tools

| Script | What it does |
|---|---|
| `make_app.sh [debug\|release]` | Builds `Release/Churchfront Screens.app` (ad hoc signed), with a freshly built Claude connector inside. |
| `build_release.sh` | Builds, signs and notarizes a release, and packages the Claude connector. |
| `make_mcpb.sh [CueScreens binary]` | Packages the Claude connector as `Connector/CueScreens.mcpb`: a fresh `cuescreens-mcp` and a manifest whose tools (`CueScreens --connector-tools`) and version come from the app. `Connector/manifest.json` is the rest of the manifest. |
| `check_mcpb.sh <mcpb> <CueScreens> <cuescreens-mcp>` | Fails if a packaged connector's tools or version differ from the app's, or its relay isn't that build. `make_mcpb.sh` runs it. |
| `release.entitlements` | Entitlements for the signed release. |
| `make_icons.swift` | Draws the app icon (`Resources/AppIcon.icns`, `Design/Icon/app-icon-1024.png`). |
| `make_logo.swift` | Draws the Screens mark in each brand colour (`Design/Logo`). |
| `make_motion.swift` | Renders generic, seamlessly looping motion backgrounds for testing and demos. |

## dev

Helpers for working on the app. None of them is part of a build.

| Script | What it does |
|---|---|
| `bridge.py` | Calls a connector tool in the running app through its local bridge. |
| `playback_sim.py` | A stand-in playback app that drives the app through Churchfront Sync. |
| `pco_mock.py` | A stand-in Planning Center Services API for testing the import. |
| `metube_mock.py` | A stand-in MeTube server for testing the download from a link. |
| `metube_test.sh` | Runs the download from a link against `metube_mock.py` on a throwaway library and prints what failed. |
| `midi_sections_test.swift` | Headless test for MIDI section markers and MIDI clock. |
| `lightkey_osc_test.swift` | Headless test for Lightkey cues sent over OSC. |
| `run_selftests.sh [SUITE ...]` | Runs the debug build's self-tests on a throwaway library (default `BUGFIX`) and prints what failed. |
