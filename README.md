# Figure Out

Figure Out is a Flutter mobile puzzle/action game where the player defeats
different shapes with gesture-specific attacks before the mission timer runs
out.

Stage and mission data come from the configured Google Sheet. See
[architecture and conventions](docs/architecture-and-conventions.md),
[Z movement](docs/z-movement.md), and [parabolic movement](docs/parabola-movement.md)
for maintained implementation notes.

## Native build preparation

The native directories are developer-local. Restore the matching Android
project (including Gradle wrapper, settings and app module) or iOS Runner
project from the owner. Retain the three tracked platform files. Confirm the
real identifiers, existing signing and intended ad profile first. Do not use
a disposable QA application ID or generated debug signing for distribution.
Use Node, Git and Python 3.9+ on the build host.

Firebase project `figure-out-76b99` uses `com.sunnyinnolab.figureout` for both
mobile apps and links to Sunny Innovation Lab GA4 property `571646469`.
Keep the two configuration files local when restoring native projects.
Android needs the Google Services Gradle plugin and `android/app/google-services.json`.
Place `GoogleService-Info.plist` in `ios/Runner/` before running `pod install`.
The Podfile adds the existing file to Runner's resources and checks for
conflicting references. Verify the analytics consent setting in AdMob before QA.
Both QA and production request `app_launched` once after Firebase initializes.
Gameplay and settings events use Firebase Analytics without the leaderboard
UUID. Web preview skips analytics. Verify delivery in Firebase DebugView.
Events sent through `AnalyticsService` include `build_type`. Release builds
without `FIGUREOUT_QA_APK=true` report `production`. Other builds report `qa`.
Rewarded ads report `rewarded_ad_requested`, `rewarded_ad_loaded`,
`rewarded_ad_failed` and `rewarded_ad_earned`.

- Windows release builds use PowerShell with one requested target.
  `pwsh -File scripts/build-android.ps1 -Target apk` or
  `pwsh -File scripts/build-android.ps1 -Target appbundle`.
  Use `pwsh -File scripts/build-android.ps1 -Target apk -LocalQaApk` for the local test
  APK with a 30-second heart refill. Regular APK, AAB and iOS builds refill
  one heart every 30 minutes.
  The wrapper locks preparation, checks prerequisites and the no-Shop
  declaration, then connects the shared optimizer before invoking Flutter.
  The Gradle hook and missing cache/worker defaults are installed in the local
  project. Existing overrides remain. Raw Flutter commands bypass wrapper
  preparation. Review android/.gradle/sunny-android/timings.jsonl and the
  release run ID. Signing, artifact verification and recording verified hashes
  are separate steps.
- On the Mac follow the [archive steps](docs/architecture-and-conventions.md#5-앱-버전-관리와-testflight-업로드).
  Install the tracked Podfile in the restored project. The Runner archive
  phase checks the SDK, local upload records and Shop status. Organizer does
  not run a project hook when Upload is clicked. Reserve the selected archive
  only before an approved upload. Check App Store Connect independently
  because other machines do not share the local ledger.

## Tech Stack

- Flutter / Dart
- Flame
- GoRouter
- Google Sheets for stages, missions, translations, and remote logs
- Firebase Analytics for mobile events and Cloud Firestore for Endless rankings
- Google Mobile Ads and UMP for rewarded ads, the Settings banner and consent
- PNG sprite gameplay shapes with Canvas paths for gestures and attack indicators
- SVG menu artwork, lossless WebP stage and tutorial images, and solid screen backgrounds

## Run

Set up the local platform scaffolding for the target before running the app.
Git tracks the Android manifest, iOS Podfile, and iOS Info.plist. Keep those
files when setting up the rest of the native project. Web preview requires
a local `web/` directory with an `index.html` that loads `flutter_bootstrap.js`.

Create `assets/.env` with `GOOGLESHEETAPIKEY` and `GOOGLESHEETID` for
stage, mission, and translation data. This file is bundled with the app.
Keep it out of Git and use credentials suitable for client-side access.

### Offline game data

The Android PowerShell build and the iOS Runner phase installed by CocoaPods
run `scripts/sync_sheet.py` before Flutter packages assets. They require
network access and stop if the current data cannot be retrieved or validated.
Run `python -B scripts/sync_sheet.py` before a standalone Flutter preview or
direct build to refresh `assets/figureout_sheet.json`. Run `pod install`
after updating the Podfile.

At startup the app uses the newer of the bundled data and the saved snapshot.
After the first frame, on resume, on reconnection and on manual refresh, it
reads `FigureOutVersion` first. Only a newer `UpdatedAtUtc` triggers a download
of stage and translation rows. A failed update leaves the active data intact.
Mission entry resolves random commands locally. An ongoing game keeps its data.

The [Translations tab](https://docs.google.com/spreadsheets/d/1eKC52evyZhEPkNkCRaAINc94kCAqvzGRg3OZuIKI3Hc/edit#gid=1870868855)
lists the seven runtime languages and German for reference. Entries marked
as fixed text document the original wording. Editing those rows alone does
not change hard-coded labels in the app.

The spreadsheet-bound [Apps Script](scripts/figureout_version.gs) handles
interactive edits. The installed `onFigureOutChange` spreadsheet change
trigger handles structural edits. API and script writers must update the UTC
stamp after publishing their edits. Formula recalculation alone does not
invoke the edit trigger.

```powershell
flutter pub get
python -B scripts/sync_sheet.py
flutter run
```

Local web preview (375 × 812 Figma reference frame):

```powershell
flutter run --no-pub -d web-server --web-hostname 127.0.0.1 --web-port 5317
```

Lint, formatting check, and automated tests after dependency resolution:

```powershell
flutter analyze --no-pub
dart format --output=none --set-exit-if-changed lib test
flutter test --no-pub --reporter expanded
```

The lint configuration includes `package:flutter_lints/flutter.yaml`.
The tracked tests cover gameplay gestures, coordinate alignment, movement
(including circular motion, blinking, and horizontal and vertical parabolic
launches), rectangle angle parsing, slice sound selection, and the rewarded ad
lifecycle. The ad test uses mocked native channels for consent, connectivity,
presentation locking, duplicate callbacks, and preparing the next ad. The
Endless mode tests cover spawn rate, triangle frequency, attack timers,
gimmick unlocks and nickname edits. Sheet parsing tests include reordered
headers. The tracked `test/tutorial_demos_test.dart` checks tutorial page
order, translated captions and tap hint timing during playback and replay.
The `test/` ignore rule still applies to new, untracked tests.

The Stage 4 Mission 3 regression tests use local mission data to verify that
clearing the normal triangles advances each `Wait 0` wave, including while an
unrelated movement effect is active. Gesture tests also cover tight loops
around small triangles, short swipes, and contact with another shape.

## Core Screens

- Main menu
- Stage select
- Mission select
- Game play
- Pause screen
- Mission clear and failure overlays
- Achievements (star icon on the stage and mission selection screens)
- Endless mode and leaderboard
- Settings, including audio, language, and animated gesture tutorials

Stage locking defaults to off. When enabled, locked stages appear in gray
with a padlock. The screen refreshes their status when the player returns.
Stage 7 is always selectable and uses its rocket
artwork. An early Stage 7 clear leaves the prior unlock progress intact.
Stage 1 has one-time introductions to forbidden shapes, ordered shapes, and
the mission timer.

Opening the stage route without navigation arguments uses the loaded stage
list. If it is empty, the app returns to the main menu. The mission route
can restore the selected stage from the web URL and loaded stage data.
Opening a mission or game route without valid stage data returns to stage
selection or the main menu.

## Endless leaderboard

The app keeps run history locally. A new personal best writes one document
to `endless_personal_bests/{installationUuid}`. The UUID is local to the
installation. Nickname changes appear locally and accompany the next record.
The app does not read or migrate the former per-run collection or add sample
players. The board orders by descending score and requests at most 50 records.
Concurrent requests share a read, and successful results stay in memory
for five minutes. For a personal best outside the top 50, the results screen
counts up to 1,000 records ahead of the player using the same descending
score and document ID order. The count is reused until the best changes or
the list refreshes. Ranks through 1,000 display exactly, followed by `1000+`.
If the query fails, the local best remains visible without a global rank.

The Spark project had no default Firestore database on 2026-12-25.
Online leaderboard activation is deferred. The client code is included,
but database creation and security rule deployment are pending.
The local UUID does not authenticate a player. Verify ownership and score
write restrictions before enabling public access.

## AdMob profiles

AndroidManifest.xml and Info.plist identify the registered Figure Out apps
for Google Mobile Ads and UMP in every profile. Both heart refills and mission
continuations use the platform rewarded unit selected in
`lib/src/config/admob.dart`. The same profile selects the Android or iOS
anchored adaptive banner below the main Settings footer. The banner is
outside the scrolling list and inside the safe area. It requires at least
320 logical pixels of usable width. Web and desktop have no banner.

`components/settings_banner.dart` attaches the view only on the current
Settings route. `services/settings_banner_placement.dart` retains the
request across navigation and shares the AdManager consent and SDK gates.
Initial load failures retry after 6 and 12 seconds. Three failures show a
localized message for 10 seconds. One extra cycle is due after another
60 seconds. A successful banner uses SDK-managed refresh. Console refresh
settings, native refresh behavior, banner impressions, and navigation on
devices remain unverified. No banner-specific automated tests were run.

- Android local QA uses `-LocalQaApk` with demo rewarded ads. The wrapper
  rejects production ads for QA. First review uses `-AdProfile FirstReview`
  (default). After Play approval use `-AdProfile Production`.
- For iOS, set the Flutter Dart define `FIGUREOUT_PRODUCTION_ADS=false`
  for first review (default). After Apple approval set it to `true` in
  the Flutter build configuration used for the Runner archive. Only release
  mode can select production units. Check the profile separately for each store.

The IDs were supplied by the owner. The rewarded ad lifecycle test uses
mocked channels. AdMob registration, built artifacts and on-device serving
require separate verification.

## Hearts and achievements

Hearts refill one at a time up to five. The normal interval is 30 minutes.
The Android wrapper sets `FIGUREOUT_QA_APK=true` for `-LocalQaApk` only,
which shortens the interval to 30 seconds. The header shows a countdown
below five hearts, `FULL` at five, and the surplus above five (e.g. `7 FULL+2`).
Spending hearts reduces the surplus first.

Selecting a playable mission or the Mini game with zero hearts opens the refill
dialog. The player can close it or choose Watch Ad once an ad is ready.
Only the earned reward refills hearts to five and clears the refill timer.
Any existing surplus is preserved. The player stays on the mission list
and can select a mission after the refill. Closing an ad without earning a
reward leaves the choice available if the balance is still zero.

The star opens seven achievements. Tap an earned reward to claim it once.
Each reward adds one heart, except the 30-day reward, which adds two.

- The tutorial achievement unlocks when the mission-start gesture guide
  first appears or when the last demo in Settings → Tutorial is completed.
  Both paths share one reward.
- Visit on 2, 3, 5, 7, 14 and 30 distinct local calendar days. Launching
  and resuming the app on the same day count as one visit. Days need
  not be consecutive.

Progress, completion dates and claims are stored locally. Visits before
tracking began are not reconstructed. The balance and claimed IDs share a
single saved record that reads the previous balance and refill deadline
on first use.

## Gameplay Rules

Each shape has its own attack gesture.

- Circle: tap
- Rectangle: swipe slash, similar to Fruit Ninja
- Pentagon: long press for the health duration
- Triangle: draw a loop around it without touching another shape. Enclosure
  checks use corners inset 12.5% toward the triangle's centroid. For triangles
  below the default size, the minimum loop area scales with the triangle's area.
- Hexagon: place two fingers on the same visible hexagon and spread them.
  The touch area extends slightly beyond the visible outline. The hexagon
  grows with the distance between your fingers and loses one health point for
  every additional 20% of its original scale. In the desktop preview, hold
  the primary mouse button and drag to stretch it.

Stage missions award zero bonus seconds for removing a shape. In Endless mode,
popping a normal circle or removing a normal ordered rectangle adds half its
starting health in seconds, with a minimum of one second.

After the rewarded ad grants the reward and closes, Continue restores the
mission's gameplay state from five seconds before failure and refills the
timer to the original mission limit. A failure within the first five seconds
restarts the mission. The rewind uses active gameplay time.

For shapes launched with `P`, slice and enclosure checks use the shape's
position at each drag sample. Circle taps also allow a small amount of
movement from the previous frame. A pentagon pauses its trajectory when
pressed and resumes it when released. Health counts appear inside the shapes.
Ordered shapes show their sequence number in a badge near the upper left.

Multiple matching shapes can be attacked at the same time when the gesture
supports it. Touching a visible forbidden shape (`-1`) ends the run immediately.
This also applies when a forbidden shape crosses the touch point of a held
pentagon. The pentagon touch outline is scaled to 110% of the painted shape.
A pentagon loses its first health point after a 500 ms hold, then one per
additional second held.

## Enemy Data

Enemy syntax follows the current parser and Google Sheet data.
The current Google Sheet uses the shape column for both enemies and wait rows.
There is no separate `e` command column.
In stage sheets, the parser expects the enemy/wait value in the Shape column
detected from the sheet layout; keep the shape, attack, movement, and position
fields aligned. See `SheetService` for the accepted layouts.

Basic format:

```text
ShapeSize_Order (Health)
```

Examples:

- `Circle3 (5)`
- `Triangle4 (10)`
- `Rectangle30:100 (15)`
- `Pentagon3 (10)`
- `Hexagon5 (20)`
- `Circle5_01 (10)` for ordered enemies
- `Triangle4_URD(1,9) (1)` for a triangle with a randomly assigned order
- `Circle5 (-1)` for dark enemies that should not be attacked

Ordered triangles display their order on the right. An enclosure that includes
a numbered triangle out of sequence applies the penalty before removing any
enclosed triangle. Ordered rectangles display a circular badge near the upper-left
corner. The badge and numeral scale with the rectangle's shorter side.

Shape size numbers map to percentage scale:

- `1` = 25%
- `2` = 50%
- `3` = 75%
- `4` = 100% default
- `5` = 125%
- `6` = 150%
- `7` = 175%
- `8` = 200%
- `9` = 250%
- `10` = 300%

Size change replaces the size number with `S(start, end, seconds)`:

```text
Circle S(4, 7, 9) (1)
Pentagon S(6, 2, 4) (2)
```

The shape spawns at size `start` and grows or shrinks to size `end` over
`seconds` seconds (same size scale as above). An order suffix still follows
it: `Circle S(4, 7, 9)_01 (1)`.

Rectangle supports explicit width, height, and an optional angle:

```text
Rectangle35:250/45 (60)
```

This means width 35, height 250 in sheet coordinate units, angle 45 degrees,
and health 60. Rectangle dimensions are independent of the numbered size table.

Use `Rectangle 35:200/RND(0, 180) (-1)` to give a forbidden rectangle a random
integer angle from 0° through 180°. `/RD(0, 180)` works the same way. The angle
is chosen when the sheet row is parsed.

## Attack Data

Attack data uses:

```text
(attackTime, damage)
```

- Health `-1` enemies do not attack automatically.
- Touching a visible forbidden shape ends the run immediately.
- Normal enemies explode after `attackTime` if not defeated, then reduce the mission timer by `damage`.
- An initial movement `Wait` delays the start of the attack timer. A successful
  attack before expiry must not apply the expiry penalty.
- For `P` and `PX`, a single negative number in `공격 (Attack)` sets the
  time lost when a normal shape enters the screen and then exits undefeated.
  `-5` deducts five seconds once. An empty Attack cell gives no exit penalty.
  A timed attack uses the pair format above.

## Move Data

Sheet Y coordinates align the centers of shapes at the same height, regardless
of shape type or size. This applies to initial positions and movement targets.
Positive Y is up.

Supported movement commands:

- `Z(x, y, speed)`: move to a point, then stop or continue to the next path command
- `Z(x, y, targetSpeed, accelerationSeconds)`: accelerate linearly from zero
  to the target speed, then continue at that speed; stop on arrival even if the
  acceleration period has not ended. Each leg, including `Back`, restarts acceleration.
- `B(x, y, speed)`: rebound movement toward a direction point, reflecting off play-area walls
- `C(radius, degreesPerSecond)`: clockwise circular movement
- `CC(radius, degreesPerSecond)`: counterclockwise circular movement
- `P(vx, vy, targetY)`: vertical parabolic launch with constant horizontal
  speed. The shape reverses at the absolute sheet coordinate `targetY`.
  Positive `vy` requires a target above the start, and negative `vy` requires
  a target below it. Enter it in the existing `이동 (Move)` column in Sheets.
  The shared sheet's existing `P` entries were converted to integer target
  coordinates. Older builds interpret the third value as gravity.
- `PX(vx, vy, gravity)`: horizontal parabolic launch. A shape enters from
  either side and exits on that same side. See the [P and PX commands](docs/parabola-movement.md).
- `L(x1, y1, x2, y2, speed)`: move repeatedly between two points
- `M(angle, speed, stopY)`: legacy movement toward the specified Y. The
  command still accepts the angle field for existing missions.
- `D(visible, hidden)`: fade in for the first 20% of the visible interval,
  stay fully visible for 60%, and fade out for the final 20%.
  Supply two durations in seconds and use a decimal point for fractional
  values. For example, `D(3.5, 3.2)` sets a 3.5-second visible phase and a
  3.2-second hidden phase.
- `DR(visible, hidden)`: use the same timing as `D` and reappear at a random
  position after each hidden interval.
- `Repeat`: loop the path from the start
- `Back`: move back through the path in reverse order, then repeat from the
  initial wait; the return journey does not add another endpoint wait
- `Wait n`: before the movement, delays its start by `n` seconds; between two
  `Z` legs, holds the shape in place for `n` seconds. `Wait RND(a,b)` samples
  a new delay on each repeated visit
- `Disappear(n)`: fades and removes the shape without a penalty or reward.
  The countdown starts when a finite `Z` path ends, or when other movement
  starts. The removed shape no longer blocks `Wait 0`.

Timing lines share the movement cell, one command per line:

```text
Wait 2
Z(200, 0, 100)
```

```text
Z(160, 0, 250)
Disappear(3)
```

## Random Data

- `RND(a, b)` (alias `RD(a, b)`): random integer, including both endpoints when
  `a` and `b` are integers
- `URD(a, b)`: unique random value between `a` and `b` within the same `Wait 0` group

## Wait Rules

- `Wait n`: wait `n` seconds before spawning the next enemy group
- `Wait 0`: wait until all current non-dark enemies and their removal effects
  have finished, including sliced Rectangle pieces
- Movement and penalty flash effects do not delay `Wait 0`.
- At the end of the mission, stop the timer when the last target is gone.
  Forbidden shapes are cleared, remaining removal effects finish, and the clear
  pop-up opens after a 0.3-second delay.
- `Wait 0` waits for newly spawned enemies to mount before checking clear state.
- Removed targets no longer block the next wave once their removal effects
  finish. A temporarily hidden D/DR target still counts if it will reappear.
- `Wait` rows are written in the shape column.
- Dark enemies with health `-1` do not block `Wait 0`

## UI Requirements

- Figma layout reference and logical web preview: `375 x 812`. The
  preview scales uniformly to fit the available panel.
- Mobile uses the available screen size and requests portrait-up orientation.
- Design touch targets for at least 48 × 48 dp on Android and 44 × 44 pt on iOS.
- App-owned Flutter text uses its authored size regardless of system font
  scaling. Native system prompts use the operating system's settings.
- Preserve smooth frame pacing and avoid unnecessary memory churn.
- The start title uses Gaegu Light from a bundled title-only subset. The title,
  decorative shapes, and line artwork render at 105% of their reference size.
  Body text uses Regular. The heart badge and shape numbers use the bundled
  GaeguHeader Bold subset. The Gaegu license is included in
  `assets/fonts/Gaegu-OFL.txt`.
- Stage selection scales the header, artwork, stage name, and page indicators
  from the Figma layout. The stage name sits below the artwork. Each loaded
  stage has one selectable dot, with a filled dot for the current stage.
  The seven artwork pairs repeat for later stages. Adjacent previews use
  half scale and 30% opacity. The shared stage and mission header has a heart
  counter, a podium icon reserved for the leaderboard, the achievements
  star and settings.
- Mission selection uses a three-column grid with Figma's hand-drawn dividers.
  Red cells mark boss missions. Filled and outlined gold stars show progress.
  The grid lists the missions available in the configured sheet. The
  bottom-right Mini game button opens Endless mode.
- Mission clears use a light background with a blue ribbon and action button
  for regular missions and orange for bosses. Pause and failure screens dim
  and blur the game. All three share exit, primary action and retry controls.
- The mission-start tutorial pairs the five gesture images with Tap, Encircle,
  Slice, Press & Hold and Stretch. The English start prompt is “Touch anywhere
  to play!” The “Don't show again” checkbox applies to the current session.
  The animated demos use
  `assets/menu/common/tutorial_hand.svg`.
- The timer bar starts green, turns yellow at 60% remaining and orange-red at
  20% remaining. A time penalty briefly overrides the color with orange-red.
  The top-right counter shows the remaining shape types and counts.
  Stage missions show the mission ID above the center of the bar, such as
  `S1-M1`.
- Triangle sizing follows the artwork's aspect ratio. Rectangle artwork keeps
  the corners proportional when stretched to match the authored dimensions.
- The five existing shapes retain their gameplay sizes. Timed attacks use
  a darker stroke along the contour. On removal, circles burst into radial
  strokes, triangles spin and shrink before bursting, stretched hexagons
  expand briefly, and held pentagons shake before bursting. Rectangles
  retain their slice animation.

## Development Notes

- Keep gameplay values in constants instead of magic numbers.
- Preserve existing game logic unless a bug fix requires changing it.
- Use Google Sheet data as the source of truth for stage and mission behavior.
- Gameplay shapes use PNG sprites and Canvas geometry. Preserve referenced
  UI and menu SVG assets, including names assembled at runtime.
- Do not delete unused code without explicit approval.

## Gameplay code layout

- `game_modes/one_second_game.dart` owns game state, Flame callbacks and
  overridable methods. Its private Dart parts share the same game instance.
  `mission_controller.dart` coordinates waves, `enemy_spawner.dart` prepares
  shapes and `mission_timer.dart` advances the countdown. `gesture_controller.dart`
  handles drag paths and `hexagon_gesture.dart` handles stretching.
  `game_pause.dart` manages suspension and `game_overlays.dart` coordinates
  introductions. `mission_result.dart` restores Continue state from the
  frames recorded by `mission_rewind.dart`.
- `game_modes/endless_game.dart` owns Endless mode gameplay. The route in
  `routes/endless_game_screen.dart` manages the screen lifecycle. The result
  overlay, leaderboard and nickname editor are separate widgets or dialogs.
- `routes/tutorial_demos.dart` owns the animation controller and page order.
  Its parts under `routes/tutorial/` define individual scenes, shared motion,
  artwork and painters. Settings audio controls live in `settings_sound_options.dart`.
- `behaviors/movement_command_parser.dart` converts movement cells into
  behaviors shared by stage and endless mode. The individual commands live
  alongside it.
- `functions/play_coordinates.dart` converts coordinates.
  `functions/gesture_geometry.dart` handles path filtering, smoothing,
  intersections, and slice calculations. The game caches the visible gesture
  dashes as a single path until the input changes. Circles reuse their paints
  and update color filters when their blink opacity changes.
- `components/game_timer_component.dart` reuses the timer outline until its
  dimensions change.
- `services/sheet_store.dart` manages downloads and offline snapshots.
  `services/sheet_service.dart` resolves headers and groups missions.
  `services/sheet_commands.dart` parses commands using the wave's random context.
  `services/random_context.dart` tracks unique random values within a wave.
- `services/audio_manager.dart` owns the players, preferences and lifecycle.
  `bgm_transition.dart` handles track changes and tempo crossfades.
  `effect_players.dart` handles overlapping effects and sustained loops.
  The manager plays one-shot effects without per-frame
  position queries. Android preloads the circle and triangle effects, the
  rectangle slice sounds, and both parts of the pentagon hold sound through
  SoundPool. The pentagon's 5-second intro
  uses a timed crossfade into the shared loop on Android. Releasing one
  pentagon keeps the loop active while another is held.

The bottom-to-top rectangle slice clip is
`assets/audio/pop_rectangle_bt.flac`. About 110 ms of quiet lead-in was
trimmed and the remaining decoded samples were preserved in the FLAC.
The original MP3 is archived at `assets/source/pop_rectangle_bt.mp3`.

The pentagon hold intro uses `assets/audio/pop_pentagon_hold_onset.flac`.
It adds harmonics from the original sound during the first 183 ms so the
start is easier to hear on phone speakers. The intro is still five seconds
long and the decoded audio after 183 ms and the separate sustain loop are
unchanged. The FLAC is 82,799 bytes. The original 81,127-byte MP3 is preserved
in `assets/source/pop_pentagon_hold.mp3`.

The shared light screen background is solid `#E4E0D3`. The old grain PNG
and its 9,236,194-byte WebP are archived in `assets/source/`, outside the
Flutter bundle.

Stage 1–7 artwork and the five mission-start tutorial images ship as lossless
WebP, with source PNGs archived under `assets/source/`. See the
[asset conventions](docs/architecture-and-conventions.md#2-에셋-구조) for paths
and size comparisons.

The stage label and dots are drawn in Flutter. Pause and mission results
share `routes/result_actions.dart`. The old stage label outline, both carousel
icons, pause box and result card are no longer bundled. The header no longer
exposes an unused stage-lock callback, and shapes use the default paint
blend mode without a constructor override.

## Agent Execution Rules

- Normally only modify code.
- Run `flutter/react build web` only when explicitly requested.
- Run builds only when explicitly requested.
- Avoid running `flutter/react clean` while the server is running.
- Use normal privileges. Request scoped elevation only when an authorized
  command needs access outside the workspace, such as the shared Flutter SDK.
- Do not run compilation, linting, Git commit/push, diff checks, tests, or deployment unless the user explicitly requests them.

## Maintenance check for 2026-12-25

The Stage 4 Mission 3 tests now wait for each wave to reach its intended
positions before drawing loops. Both variants passed in the full suite.
Flutter analysis reported no issues, all 91 Dart files passed the format
check and all 24 tests passed. This check did not include a mobile build,
device testing or live Firestore, Analytics or ad delivery.

### Modularization checks on 2026-12-25

Work started on `main` at `0061392` with existing local edits. After each
stage, Flutter analysis and the Dart formatting check passed. The full local
suite passed at each step.

| Extraction | Dart files checked | Tests passed |
| --- | ---: | ---: |
| Game engine | 99 | 24 |
| Tutorial scenes and painters | 112 | 26 |
| Endless gameplay, results and dialogs | 116 | 27 |
| Audio, sound settings and sheet commands | 120 | 28 |

These earlier checks covered the working tree at the time, including both
tutorial tests. Visual comparisons on devices and native builds remain unverified.

## Historical notes

The dated entries below record the state at each review. Follow the sections
above for current setup, behavior and verification commands.

## Conversation delivery scope: 2026-10-31

The delivery includes the earlier uncommitted work from this conversation as
well as the cleanup and lint follow-up. Earlier fixes already in the baseline
history remain in place; they are not reapplied or merged from another branch.

- Web preview: fit a `393 x 852` portrait frame inside the side panel, avoid
  blocking the initial web screen on browser audio playback, and bundle the
  locally supplied `assets/.env`. Credentials themselves remain untracked.
- Stage selection: enable mouse dragging as well as touch swipes; one clickable
  indicator per loaded stage navigates to the matching page. The source sheet's
  stage ordering is preserved.
- Settings/audio: add persisted All Sounds, Sound Effects, and BGM controls in
  the existing seven UI languages; synchronize the app-bar BGM control, stop
  muted effects, guard duplicate playback starts, and repair Settings Back
  navigation and its touch area. Preference key: `figureout.audio-preferences.v1`.
- Gameplay: completely hidden D/DR shapes do not block enclosure/path checks or
  circle taps. D preserves the authored position; only DR randomizes it.
  Preserve slice endpoints through resampling/smoothing, avoid applying a drag
  penalty after a tap, and wait for sliced Rectangle pieces before `Wait 0`
  starts the next wave.
- Timing/movement: keep initial and intermediate fixed/random waits in the Z
  sequence, repeat the leading wait after `Back`, and start attack timers only
  after the initial movement wait. Match D/DR as complete command lines so the
  `D` in `RND(...)` cannot create a blinking behavior accidentally.
- Commands: smooth D/DR fade-in and fade-out; `C` clockwise and `CC`
  counterclockwise; the original gravity-based `P` parabolic launches; optional fourth Z
  argument for linear acceleration. See [P](docs/parabola-movement.md) and
  [Z](docs/z-movement.md) for parameters and behavior.
- The rejected falling-defense and Simon memory modes are absent from the
  current Dart implementation. No such mode is restored by this delivery.
- Stage/mission rows (including Stage 5 M6 Fruit Ninja and Stage 6 M3/M4
  variants/layouts) live in the [Google Sheet](https://docs.google.com/spreadsheets/d/1eKC52evyZhEPkNkCRaAINc94kCAqvzGRg3OZuIKI3Hc/edit).
  Sheet-only edits, row heights, and Google Cloud account/credential settings
  are external state, not Git changes. Their live contents were not rechecked
  or modified during this handoff.
- Include the user-approved full `pubspec.lock` changes, not only the three
  dependency removals: characters 1.4.1, matcher 0.12.20,
  material_color_utilities 0.13.0, meta 1.19.0, test_api 0.7.12, and
  vector_math 2.4.4; locked Dart requirement `>=3.11.0-0 <4.0.0`.
  This is an explicitly approved exception to the usual lockfile delivery
  restriction in the architecture document. No SDK upgrade was run for delivery.

- Include the user-approved `analysis_options.yaml` exclusions for `build/**`,
  `android/**`, and `ios/**`; `lib/` remains subject to Flutter lint rules.
  No further analysis is run during this handoff.

Only `main` and its single worktree are present. Review found no additional
local branches/worktrees requiring a separate commit or push. No merge is part
of this handoff. The lint result below belongs to the preceding authorized lint
request; this documentation/Git delivery does not rerun builds, lint, or tests.
No release build, store upload, deployment, or device/gameplay verification is
claimed by the source delivery.

## Maintenance check: 2026-10-31

- Baseline: `main` at `11f4f2e218f1da503502657fece20861b347e267`, with existing
  uncommitted gameplay, settings, and data-loading changes preserved.
- Removed 117 unreferenced assets (41,060,423 source bytes, approximately 39.2 MiB),
  four unreachable Dart files, unused helper APIs/state, and the unused direct
  dependencies `google_fonts`, `carousel_slider`, and `cupertino_icons`.
- Asset review included constructed paths for stars, stage cards, audio tracks,
  result panels, the no-hearts overlay, and the Flame pause button. Local Dart
  imports and retained asset paths resolve. These are static checks, not device QA.
- `flutter pub get --offline` completed. `analysis_options.yaml` now enables the
  declared Flutter lint rules and is no longer ignored by Git.
- `flutter analyze --no-pub`: **0 errors, 0 warnings, 93 informational findings**;
  exit code 1, so the lint run is not clean. Remaining findings include naming,
  override annotations, logging, and async `BuildContext` use. They remain visible;
  no rules were suppressed. The earlier default analyzer reported 28 findings
  before the missing lint configuration was restored; the totals are not comparable.
- No build, gameplay/device QA, commit, push, or deployment was performed for
  this cleanup. Source bytes removed are not a measured package-size reduction.

### Follow-up: resolve the remaining 93 lint findings

- Baseline: the cleanup above, with 93 informational findings and existing
  uncommitted changes preserved; branch and HEAD remain unchanged.
- Renamed 46 Dart files to `snake_case` and updated imports and documentation.
  Normalized app/type/constant names, added explicit field types and override
  annotations, matched callback parameter names, and added required braces.
- Preserved gameplay conditions and values. Removed pass-through overrides and
  the duplicate endless-mode timer field (using the same initialized base field).
  Local function declarations retain the same arguments and calculations.
- Added mounted checks after async initialization/navigation waits, including
  the endless-mode load continuation. Closed screens no longer access a stale
  context or start a game after disposal. Reward callbacks and persistence keys
  remain unchanged.
- Diagnostic messages now use the existing debug-level `LoggerService`; this
  level stays local and does not append to the logging sheet. Analytics calls
  and payloads were not changed.
- `flutter analyze --no-pub`: **No issues found** (0 errors, warnings, or infos).
  Lint rules remain enabled; no new suppressions or exclusions were added. Local imports were checked
  with exact path casing. No build or device/gameplay QA was performed.

## 2026-10-12 전역 정책 적용 범위

[공통 지침](https://github.com/ssongyc/development-policies/blob/main/AGENTS.md)의 해당 분야를 적용합니다. 새 사용자용 문구의 사전 승인, 기존 작업·서명 보존, 품질을 유지하는 자산 최적화, 언어·시트·광고·IAP 규칙과 출시 전 점검은 프로젝트의 실제 기능 범위 및 승인 예외와 함께 판단합니다. APK/AAB 공동 작업·캐시 입력·QA/출시 ABI 분리·TestFlight 제출 전용 재시도는 기존 빌드 경로에서 구현 여부를 확인해야 합니다.

이번 반영은 공통 지침 연결과 확인된 일부 소스/설정 차이의 보완이며, 전체 기능의 정책 준수나 출시 준비 완료를 뜻하지 않습니다. 기존 미커밋 변경을 보존했으며 빌드·린트·테스트·스토어 업로드는 실행하지 않았습니다. 호환성이 확인되지 않은 SDK/AGP 일괄 업그레이드, 신규 문구, 자격 증명 변경은 수행하지 않습니다.

### 2026-10-12 승인 후 검증

analyze: 실패 또는 차단(원본 로그 확인); test: 실패 또는 차단(원본 로그 확인). 앞 절의 미실행 기록은 소스 반영 당시 상태입니다. Android APK/AAB 및 기기 검증 완료를 뜻하지 않습니다. 이번 커밋에는 정책 적용 변경만 포함하며 기존 다른 작업과 생성 산출물은 보존·제외합니다.

### 2026-11-03 rewarded callback and retry review

Reward presentation now reserves one immutable ad instance, ignores duplicate terminal/reward callbacks, rejects overlapping shows, and discards cached ads after one hour (also checked before reuse after suspension). A late earned callback is handled at most once. Heart credit is persisted on the earned callback instead of depending on a still-open dialog; checkpoint continuation waits for both earned and closed signals and a mounted route. Per the user's explicit decision on 2026-11-03, a failed/unavailable ad no longer bypasses the checkpoint reward requirement; the existing continue overlay remains available for a user retry. No new app-facing text was added.

`flutter analyze --no-pub` on the three affected source files and the regression test passed after correcting one braces-style finding. `flutter test --no-pub test/ad_manager_lifecycle_test.dart` passed against the real manager and SDK Dart objects with a mocked native channel: duplicate/late earned callbacks, duplicate dismissal, overlapping presentation, one-hour cache expiry, and next-load-without-auto-show. This is mock-boundary evidence, not device verification. This app uses consumable hearts/continuation rather than a timed ad-free entitlement, so benefit-expiry testing does not apply in the same way. Android device QA and iOS remain unverified. At the time of this review, demo IDs and the missing UMP integration were separate release-readiness limitations. The current manager now checks UMP consent before requesting ads and still uses demo rewarded IDs.

## 2026-11-10 보상 광고 오프라인 복구 — 소스 반영

`lib/src/services/ad_network.dart`가 connectivity_plus 6.1.5의 연결 상태를 확인하고, `lib/src/services/ad_manager.dart`가 보상 광고 준비와 표시에 반영합니다.
최초 연결 확인 전·확인된 오프라인 중에는 새 보상 광고 요청과 표시를 막고,
기존 재시도 횟수·예정 시각 및 진행 중 SDK 요청의 콜백 소유권을 보존합니다.
연결 복구는 남아 있는 준비만 재개하며 실패 횟수 소진을 초기화하거나 자동 재생하지 않습니다.
팝업 진입 시 만료 광고 교체 준비를 요청하며, 오프라인이면 연결 복구 후 이어갑니다.
준비 완료 후 기존 Watch Ad 버튼을 새로 눌러야 표시됩니다.

상세 기준은 [공통 광고 정책](https://github.com/ssongyc/development-policies/blob/main/skills/mobile-app-production/references/rewarded-ads.md#confirmed-offline-state-and-rewarded-requests)을 따릅니다.
이번 변경은 소스 검토와 필요한 의존성·잠금 파일 갱신 범위입니다. 새 앱 문구·번역, 보상 기간, 광고 ID, UMP 설정은 변경하지 않았습니다.
빌드·린트·테스트·기기 설치·커밋·푸시는 실행하지 않았습니다. 기존 APK·AAB·TestFlight에 포함됐다는 의미가 아닙니다.
다음 승인된 검증에서 오프라인 시작, 재시도 대기 중 단절, 늦은 로드 콜백, 백그라운드 복귀,
오프라인 중 만료 팝업 열기, 복구 후 새 Watch Ad 탭을 확인해야 합니다.

## Maintenance check for 2026-11-24

- Added distance-based hexagon pinch scaling in Stage and Endless play,
  expanded the touch area, and retained primary mouse dragging for desktop.
- Removed unreachable hexagon auto-growth, unused game constants and state,
  and the unused leaderboard serialization method.
- The earlier maintenance run of `flutter analyze --no-pub` reported no
  issues. All eight tests passed with `flutter test --no-pub --reporter expanded`.
  Physical-device pinch behavior remains unverified.

## Maintenance check for 2026-11-26

- Removed the unused `assets/audio/pop.mp3` and its default argument from
  `AudioManager.playPopSound`. Every caller supplies its own effect. Removed
  the unused `URDField.shape` enum value.
- Before delivery, `flutter analyze --no-pub` reported no issues and all 11
  tests passed with `flutter test --no-pub --reporter expanded`. The suite
  includes rectangle angle parsing and Stage 4 Mission 3 wave progression.

## Maintenance check for 2026-12-02

- Removed unused screen dimensions, stage counters, and drag-circle
  state from the game. Gesture input and stage index validation remain in use.
- On a Galaxy M33 at 120 Hz, a separate Flutter profile build measured the
  24-circle scene twice per condition. Disabling playback-position queries
  for one-shot effects reduced UI frame time p95 from 5.46–5.50 ms to
  2.37–2.44 ms and frames exceeding the 8.33 ms UI or raster budget from
  34/1,353 to 5/1,422. The comparison isolates the position queries.
- Before rebasing the local changes onto the latest `origin/main`,
  `flutter analyze --no-pub` reported no issues and all 12 tests passed with
  `flutter test --no-pub --reporter expanded`. The movement regression covers
  `P` and `PX` entry and exit on all four edges.

## Maintenance check for 2026-12-03

- The Figma comparison in the web preview covered Stage 1 and Stage 2
  selection, page indicator navigation, and the failure popup and retry.
  At that point the clear popup was compared in source only. The device
  comparison and later source fixes are recorded below.
- At the time, stage PNGs used a higher-quality scaling filter while the team
  awaited high-resolution artwork and the artist's source files.
- Removed the unread critical-time flag, the unused forced nickname refresh
  argument, and the unused outline option for sliced rectangle pieces.
- Before syncing with the newer upstream audio changes, `flutter analyze
  --no-pub` reported no issues and all 12 tests passed with `flutter test
  --no-pub --reporter expanded`.

## Android UI QA follow-up for 2026-12-03

- The local Android QA APK was built from `71910ef` as version 1.0.0 (85)
  with the isolated application ID `com.sunnyinnolab.figureout.qa`. The APK
  contained Google's rewarded demo ad unit and UMP 3.1.0. The one-minute
  reward override was inapplicable because ads grant consumable hearts or
  mission continuation.
- The installed APK matched the delivered binary on the Galaxy M33.
  Device QA exercised the start screen, stage swipes and page indicators,
  mission selection, pause and resume, failure and retry, and the Stage 1
  Mission 1 clear screen and Next button. Ad delivery and the consent prompt
  were outside that device check.
- On Galaxy M33 (Android 16, system font size 170%), QA build 85 showed
  clipped failure-popup text and an overlapping stage-lock control and heart
  badge. The app root now uses authored text sizes, the result panel expands
  for wrapped translations and scrolls when needed, and the header gives the
  heart badge its own space.
- Long rectangles now render adjacent artwork bands within shared hard
  boundaries to address the seam seen in Stage 5 Mission 3. The same sprite
  and proportional ends are used for horizontal and vertical rectangles.
- Both tutorial views use a temporary vector redraw of the hand icon. The
  original PNG is preserved in `assets/source/`. The stage illustrations and
  final hand artwork still need the artist's source files. The layout and
  artwork fixes following device QA have not yet been verified on a new APK.

## Dependency and resource maintenance for 2026-12-03

- Removed twelve unused keys from the bundled translation
  map and two unused analytics service methods, `flush` and `reset`.
- Synchronized the lockfile with the existing `ringer_mode` declaration.
  `flutter pub get --offline` resolved version 1.0.2 and kept the other
  dependency versions.
- `flutter analyze --no-pub` reported no issues. All 13 tests passed with
  `flutter test --no-pub --reporter expanded`.

## Gameplay verification for 2026-12-06

- Earlier Galaxy Jump profile tests measured microphone-detected sound from
  the gesture event. Preloading reduced the median from 233.5 to 119.9 ms for
  triangle enclosure, 192.5 to 114.8 ms for one circle, and 190.6 to 119.0 ms
  with 24 circles. With 24 circles, 11 baseline and 10 updated trials passed
  the acoustic filter. A separate rendering comparison found that 24-circle
  input-to-raster p95 went from 24.0 to 19.8 ms with little median change.
- In a separate eight-trial-per-direction comparison on the same device,
  trimming the bottom-to-top rectangle sound reduced its median from 231.5
  to 116.9 ms. The other three directions measured 111.9–118.7 ms in that
  build. Those figures predate the upstream left/right sound tuning.
- With the 200 ms hold threshold, preloading pentagon audio reduced
  hold-recognition-to-speaker onset from 270.6 to 247.7 ms in eight trials
  per condition. A two-finger check found that the shared loop continued
  after the first release and stopped after the last release.
- A later Galaxy Jump comparison used the same preloaded player for both
  intro assets. The median from hold recognition to the sustained sound
  detected by the microphone fell from 243.1 to 132.6 ms, with seven valid
  trials per condition. The loop stayed audible when the first finger was
  released and stopped after the last finger was lifted.
- The Android QA APK for this audio update is version 1.0.0 (85) with the
  isolated application ID `com.sunnyinnolab.figureout.qa`. The exported APK
  was checked for the revised pentagon intro, Google's rewarded demo ad unit,
  and UMP 3.1.0. The device measurements above came from profile builds.
- Removed the unused movement behavior `command` API and reused the shared
  point-in-polygon function for triangle hit tests. After the pentagon audio
  update, `flutter analyze --no-pub` reported no issues and
  `flutter test --no-pub` passed all 14 tests, including
  small-triangle enclosure, short swipes, and obstacle contact.

## Gameplay verification for 2026-12-07

- Migrated 222 existing `P` commands across the Stage 1, 2, 3, 7, and 8 tabs
  to integer target Y coordinates in the existing Move column. The migration
  preserved the other movement arguments and wait lines. See the
  [conversion formula and examples](docs/parabola-movement.md#공유-시트).
- `flutter analyze --no-pub` reported no issues and
  `flutter test --no-pub --reporter expanded` passed 20 tests. The checks
  include grazing a triangle vertex, slicing a moving rectangle, holding a
  moving pentagon, and continuing after a normal or early failure.
  The Continue tests exercise the game after reward handoff. On-device ad
  playback and the complete ad-to-game flow were outside this run.

## Maintenance check for 2026-12-10

- Archived the unused grain WebP outside the Flutter bundle, retaining both
  it and the original PNG.
- Before syncing with the upstream Endless mode changes, `flutter analyze
  --no-pub` reported no issues and `flutter test --no-pub --reporter expanded`
  passed all 20 tests. The run covered game over when a forbidden shape crossed
  a held finger.

## Figma mission selection and maintenance for 2026-12-20

- Applied the shared light background `#E4E0D3`, ink color `#232323` for
  the updated text, and the 16-unit minimum to the small UI labels that
  were revised. The mission screen uses the original Figma divider SVGs
  and Mini game label and Stage 1 icon. The button opens Endless mode.
  [Figma common styles](https://www.figma.com/design/BYelxDaqLdWnChnzpC23BU/Figureout?node-id=886-11645) ·
  [Figma mission screen](https://www.figma.com/design/BYelxDaqLdWnChnzpC23BU/Figureout?node-id=886-11436)
- Mission tiles follow sheet data and saved completion. The Stage 1 web
  preview showed eight available missions. Mission 1 entry, browser Back
  to the grid, and Mini game entry into Endless mode were verified.
- The mission header and back arrow still differ from the Figma frame.
  Gameplay still scales one sprite per shape type. The size-specific
  gameplay artwork proposal remains open. The other stage variants,
  result dialogs, and hit animations were outside this web comparison.
  [Figma shape-size proposal](https://www.figma.com/design/BYelxDaqLdWnChnzpC23BU/Figureout?node-id=889-11992)
- Removed the unused `StageScreen_box.png` and the unused menu bar
  `backgroundColor` parameter. Formatted 62 Dart files and added braces
  to eight existing `if` statements without changing their conditions
  or bodies.
- Before delivery, the format check passed for all 82 Dart files,
  Flutter analysis reported no issues, and all 24 automated tests passed.
  Delivery did not rerun compilation, lint, or tests.
