# CLAUDE.md: Lucas in the Wind (iOS)

You are building **Lucas in the Wind**, a personal-use iPhone app that maps whether the wind blows **up, down or across each slope**, hour by hour, for snowkiting and kite-skiing in British Columbia and Alberta. It is fully standalone: **no backend, no domain, no accounts**. The phone pulls public data directly.

## Read first, in this order
1. `Handover/00-START-HERE.md`: mission, milestones, definition of done
2. `Handover/01-product-spec.md`: what the user sees
3. `Handover/02-data-sources.md`: every endpoint, verified 2026-12-09, with traps
4. `Handover/03-slope-wind-algorithm.md`: the maths (the core of the app)
5. `Handover/04-architecture.md`: modules, types, concurrency, storage
6. `Handover/05-milestones-and-tests.md`: build order and the exit test for each milestone

## Non-negotiables
- **Clean room.** Work ONLY inside this folder (the project root: it holds `LucasInTheWind.xcodeproj`, `CLAUDE.md` and `Handover/`). Never open `~/Claude Code/Project Lucas in the Wind/research/`, never browse or fetch `wind.skeenahub.ca` or `github.com/brycetshaw/slope-wind`. That project has no licence; our maths comes from `Handover/03` and is independently derived.
- **Golden tests are the oracle.** `Handover/golden/golden-v1.json` was produced by `Handover/tools/reference_slopewind.py` from the real fixtures. The Swift `SlopeWindMath` must reproduce it within the stated tolerances. Never edit the golden file or loosen a tolerance to make a test pass; fix the Swift.
- **Missing is not zero.** `null` in model data means "no data" (past the model horizon). It must never become 0 m/s.
- **Numbers come from data, never from the LLM.** On-device AI only phrases facts it was given; a validator rejects any number or name not in the facts (see `04-architecture.md` §AI).
- **Everything runs in the simulator.** The app has a Fixture data mode (`-UseFixtures YES` launch argument, the default for UI tests) that reads `Handover/Fixtures.bundle` (added to the app target during Setup; Xcode copies a `.bundle` as ONE item with its folders intact) and uses a bundled offline map style, so it makes zero network requests and runs deterministically.
- **Commit after every milestone** (git is initialized in this folder). A crash should cost at most one milestone.
- Swift 6 strict concurrency, SwiftUI, iOS 27 deployment target, no third-party dependencies except **MapLibre Native 7.1.0** via SPM.

## Commands
- Build and test: `xcodebuild test -scheme LucasInTheWind -destination 'platform=iOS Simulator,name=iPhone 18 Pro'`
- Regenerate the goldens (only if fixtures are deliberately re-captured): `python3 -I Handover/tools/reference_slopewind.py Handover`

## Done means
The milestone's exit test in `05-milestones-and-tests.md` passes, the full test suite is green, the app runs in the iPhone 18 Pro simulator, and you have looked at a screenshot of the new screen.
