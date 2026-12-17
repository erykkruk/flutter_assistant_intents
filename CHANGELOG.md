# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.6.1] - 2026-12-10

Fixes the Android build of apps that turn on AGP 9 built-in Kotlin. No Dart,
Kotlin or Swift code changed, and minSdk, compileSdk and the Flutter and Dart
constraints stay the same.

### Fixed
- Android: the plugin applies the Kotlin Gradle Plugin only when built-in
  Kotlin is off (AGP 8, or AGP 9 with `android.builtInKotlin=false`). Apps on
  AGP 9 with `android.builtInKotlin=true` no longer fail with "The
  'org.jetbrains.kotlin.android' plugin is no longer required for Kotlin
  support since AGP 9.0", and Flutter no longer warns that
  flutter_assistant_intents applies KGP.
- Android: `jvmTarget` 17 is set through `kotlin { compilerOptions }` when
  the Kotlin extension provides it, and through `kotlinOptions` on older
  Kotlin Gradle Plugin versions.

## [1.6.0] - 2026-12-02

### Added

- **`donateAction(action, parameters:)`: donations for the generic action
  layer.** The task preset could already teach the system what the user did
  in the app; custom actions could not. On iOS it donates the custom
  `AppIntent` bound to the action through `IntentDonationManager` (Siri
  Suggestions, Spotlight, Lock Screen). Intents generated from
  `assistant_intents.yaml` register themselves; hand-written intents register
  once from Swift with `AssistantIntentBridge.shared.registerDonation(forAction:)`.
  On Android it reports every plugin shortcut (dynamic or pinned) bound to the
  action as used, for launcher ranking and predictions. Resolves to whether
  anything was donated, false when nothing is bound to the action.
- **Pinned Android shortcuts.** `requestPinAndroidShortcut(shortcut)` asks the
  launcher to pin an `AndroidCustomShortcut` to the home screen
  (`ShortcutManagerCompat.requestPinShortcut`); tapping it runs `onAction` like
  the dynamic shortcut. `canRequestPinAndroidShortcut()` tells whether the
  launcher supports it. Both resolve to false on iOS and on launchers without
  pin support, so no OS version check is needed in the app.
- The new Dart calls live in the `AssistantIntentsActions` extension on
  `AssistantIntents`, so classes implementing `AssistantIntents` (test fakes)
  keep compiling.

### Fixed

- **Generated intents never showed confirmation prompts.** The custom intents
  and the `task_preset: wrappers` Add/Complete intents written by the
  generator did not pass themselves to the bridge, so a handler answering
  `needsConfirmation` always got the fallback message, even on iOS 26. They now
  adopt `AppIntentConfirming` and pass `confirming: self`, like the built-in
  intents. Re-run `dart run flutter_assistant_intents:generate` to pick it up.
  Below iOS 26 nothing changes: the fallback message is still spoken.

### Changed

- The generated Swift file also imports `Foundation` and contains a
  `GeneratedAssistantDonations` class (Objective-C name
  `FlutterAssistantIntentsGeneratedDonations`) when the YAML declares custom
  actions.

## [1.5.2] - 2026-12-02

### Changed

- Example app: no analyzer warnings on Flutter 3.50, which deprecates `package:flutter/material.dart`. Library code is unchanged, and the minimum SDK stays the same.

## [1.5.1] - 2026-12-02

### Changed

- CI builds a fresh app with this plugin on iOS (Swift Package Manager on and off) and Android. No library changes.

## [1.5.0] - 2026-10-15

### Added

- **Donations.** `donateAddTask`, `donateCompleteTask` and `donateQueryTasks`
  tell the system the user just did that action in the app's own UI. iOS
  donates the built-in task intents through `IntentDonationManager` (Siri
  Suggestions, Spotlight, Lock Screen); Android reports the matching launcher
  shortcut as used (`ShortcutManagerCompat.reportShortcutUsed`).
  `reportAndroidShortcutUsed(id)` does the same for custom Android shortcuts.
  Works on every supported OS version (iOS 16+, Android minSdk 21).
- `AndroidCustomShortcut.icon`: name of a host app drawable or mipmap used as
  the shortcut icon, falling back to the generic action icon. The generator
  accepts it as `android_shortcut.icon`.
- README demo GIFs (Android launcher shortcuts, iOS Spotlight and Shortcuts
  app). They are excluded from the published package via `.pubignore`.
- Debug-mode warnings in `updateShortcuts()` for `AndroidCustomShortcut`
  entries the native side skips or overwrites silently: a blank `id` or
  `action`, a duplicate `id`, or an id with the reserved
  `flutter_assistant_intents.` prefix. They are printed with `debugPrint`;
  nothing is thrown and the config is sent unchanged, so existing apps and
  their tests behave as before. Release builds print nothing.

### Fixed

- **Android: stale shortcuts stayed in the launcher forever.** A custom
  shortcut dropped from `AndroidShortcutsConfig.customShortcuts`, or the task
  preset after switching to `publishTaskShortcuts: false`, remained published
  because `pushDynamicShortcut` only adds. `updateShortcuts()` now removes
  plugin shortcuts that are no longer configured. Ownership is detected by the
  plugin's launch-intent extra, so shortcuts the host app publishes itself are
  still never touched, and pinned copies stay pinned.

## [1.4.0] - 2026-08-24

### Added

- **Confirmation prompts (iOS 26+).** A handler can answer with
  `AssistantTaskResult.needsConfirmation(dialog:, options:)` instead of an
  outcome. The assistant speaks the question, offers the `AssistantChoice`
  options, and calls the same handler again with the picked option's id in
  `request.choice`. Backed by the `requestChoice(between:dialog:)` API
  introduced in the iOS 26 App Intents framework.
- `AssistantChoice` and `AssistantChoiceStyle` (`normal`, `destructive`,
  `cancel`), plus the shared `AssistantChoice.cancel` option. Unknown style
  names decode to `normal`, so a newer native side cannot break an older
  Dart side.
- `choice` on `AddTaskRequest`, `CompleteTaskRequest` and
  `AssistantActionRequest`: null on the first call, the chosen option id on
  the follow-up.
- `AppIntentConfirming` on the Swift side. The built-in intents adopt it;
  host apps declaring their own intents add the conformance and pass
  `confirming: self` to `AssistantIntentBridge` to get prompts too.

### Changed

- `flutter_lints` raised to `^6.0.0`; the package analyzes clean under the
  stricter rule set.

### Notes

- Where a prompt cannot be shown (iOS below 26, Android shortcuts, or a call
  site that passes no intent), the action stays **unperformed** and the
  assistant speaks the `fallbackMessage`. That is the safe default for the
  destructive operations confirmations are meant for.
- A single intent run resolves at most 3 confirmation rounds, so a handler
  that keeps asking cannot trap the user in a dialog loop.

## [1.3.1] - 2026-07-14

### Added

- Generator cleanup: previously generated files are tracked in a manifest
  (`.dart_tool/flutter_assistant_intents/outputs.json`); when output paths
  change, stale files are deleted and their `project.pbxproj` entries
  removed — but ONLY files still carrying the `// GENERATED by …` marker.
  Hand-written files at old paths are never touched.

## [1.3.0] - 2026-07-14

### Fixed

- **Siri routed "Add a task in <app>" to Reminders instead of the app.** Siri's
  built-in Reminders domain claims utterances that open with "add/create a
  task", so the trailing app name never reached `AddTaskIntent`. The add-task
  shortcut now also advertises app-name-first phrases ("Add a <app> task",
  "New <app> task", "Create a <app> task", "<app> add a task"), which Siri
  matches to the app shortcut. The previous phrases are kept as fallbacks.
  Complete-task and query-tasks phrases are unaffected (they never collided
  with a system domain).

## [1.3.0] - 2026-07-14

### Added

- **YAML-driven code generation** (`dart run flutter_assistant_intents:generate`):
  declare actions once in `assistant_intents.yaml` and the tool generates the
  Runner's Swift App Intents (typed parameters, Siri phrases, task preset as
  `package` re-export or `wrappers`), registers the file in `project.pbxproj`
  (idempotent), and emits Dart glue (action-id constants +
  `generatedAndroidShortcuts`). `--init` scaffolds a starter config;
  validation enforces Apple's phrase-token and 10-shortcut rules.
- New dependency: `yaml` (used by the generator CLI).

## [1.2.0] - 2026-07-13

### Added

- **Swift Package Manager support** on iOS (dual with CocoaPods): sources
  moved to `ios/flutter_assistant_intents/Sources/…` with a `Package.swift`;
  the podspec points at the same sources, so both integrations work.

## [1.1.0] - 2026-07-13

### Added

- **iOS cold-start support**: the plugin can boot a headless `FlutterEngine`
  when Siri runs an intent while the app process is not alive. Enable with
  `FlutterAssistantIntentsPlugin.setPluginRegistrantCallback` (optionally
  with a dedicated Dart `entrypoint`); a `handlers.sync` handshake removes
  the engine-boot race.

## [1.0.0] - 2026-07-13

First stable release — API considered stable from here on (SemVer).

### Changed

- Promoted 0.1.0 to stable with no API changes: task preset
  (`onAddTask` / `onCompleteTask` / `onQueryTasks`) + generic action layer
  (`onAction`, custom iOS intents via `AssistantIntentBridge.performAction`,
  Dart-defined custom Android shortcuts).

## [0.1.0] - 2026-07-13

### Added

- Typed Dart handler API: `AssistantIntents.instance.registerHandlers(...)`
  with optional `onAddTask`, `onCompleteTask`, `onQueryTasks` callbacks
  (task preset) and a generic `onAction` callback for app-defined actions.
- Typed models: `AddTaskRequest`, `CompleteTaskRequest`, `QueryTasksRequest`,
  `AssistantActionRequest`, `AssistantTask`, `AssistantTaskResult`,
  `TaskQueryFilter`, `AndroidShortcutsConfig`, `AndroidCustomShortcut`.
- iOS (16+): App Intents implementation — `AddTaskIntent` (title, due date,
  notes), `CompleteTaskIntent`, `QueryTasksIntent`, an `AppShortcutsProvider`
  with app-name-based invocation phrases (short titles + SF Symbols), and
  `FlutterAssistantIntentsPackage` (`AppIntentsPackage`) for host re-export.
- iOS: public `AssistantIntentBridge.performAction(id:parameters:)` so host
  apps can declare custom intents with their own Siri phrases whose logic
  lives in Dart; hard 10 s timeout on every Dart round-trip so a silent
  handler can never hang Siri.
- Android: dynamic app shortcuts ("Add task", "Today") published additively
  via `ShortcutManagerCompat.pushDynamicShortcut` (host shortcuts are never
  replaced), with icons and ranks; fully Dart-defined custom shortcuts
  routed to `onAction`.
- `updateShortcuts()` — no-op-safe refresh of platform shortcut donations
  with configurable Android labels, task-preset opt-out and custom
  shortcuts.
- Runnable `example/` app (Android + iOS hosts) demonstrating the task
  preset, the generic action layer and the required iOS
  `AppIntentsPackage` re-export.
- Dart-layer tests with a mocked method channel.
