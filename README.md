# flutter_assistant_intents

Expose app actions to voice assistants — **iOS App Intents** (Siri,
Spotlight, the Shortcuts app) and **Android app shortcuts** — through one
typed Dart handler API.

Two layers, mix freely:

- **Task preset** (batteries included): `onAddTask` / `onCompleteTask` /
  `onQueryTasks` back ready-made Siri intents and launcher shortcuts for
  task/todo apps. Product-agnostic — iOS phrases use the application-name
  token, Android labels are passed in (and localizable) from Dart.
- **Generic action layer** (any app domain): register `onAction` in Dart and
  route *your own* intents to it — custom iOS `AppIntent`s with your own Siri
  phrases (one small Swift declaration each, template below) and fully
  Dart-defined custom Android shortcuts.

> **Why the Swift declaration?** App Intents metadata is compiled statically
> — Siri discovers intent *types* and phrases at build time, so no plugin can
> create new intent types at runtime from Dart. This is an Apple platform
> constraint, not a library choice. The split this plugin makes is: intent
> *type + phrases* in Swift (a few lines, no logic), all *fulfillment logic,
> parameters and results* in Dart. On Android, custom shortcuts are 100%
> Dart-defined.

## Demo

<table>
  <tr>
    <td align="center">
      <img src="https://raw.githubusercontent.com/erykkruk/flutter_assistant_intents/main/doc/media/android-shortcuts.gif" width="220" alt="Android launcher long-press menu with the plugin's shortcuts; tapping Clear completed tasks opens the app, which shows the Dart handler's reply" />
      <br /><sub>Android: launcher shortcuts (custom icon) run the Dart handler</sub>
    </td>
    <td align="center">
      <img src="https://raw.githubusercontent.com/erykkruk/flutter_assistant_intents/main/doc/media/ios-spotlight.gif" width="220" alt="iOS Spotlight search showing the app's App Shortcuts Clean Up, Add Task and Complete Task as the top hit" />
      <br /><sub>iOS: App Shortcuts in Spotlight</sub>
    </td>
    <td align="center">
      <img src="https://raw.githubusercontent.com/erykkruk/flutter_assistant_intents/main/doc/media/ios-shortcuts-app.gif" width="220" alt="iOS Shortcuts app listing the example app's App Shortcuts: Clean Up, Add Task, Complete Task, Show Tasks" />
      <br /><sub>iOS: the same actions in the Shortcuts app</sub>
    </td>
  </tr>
</table>

Recorded from the [example](example/lib/main.dart) app on an Android 14
emulator and an iOS 26.5 simulator. Siri itself cannot be recorded on the
simulator, and iOS Simulator 26.5 cannot run App Shortcuts at all (Apple
bug FB23504349), so the iOS clips show discovery; running them needs a
device.

## Support matrix

| Capability | iOS | Android |
|---|---|---|
| Voice: "Add a task in `<app>`" (spoken title + due date + notes) | ✅ App Intents, iOS 16+ ¹ | ❌ (AppFunctions later, see below) |
| Voice: "Complete a task in `<app>`" | ✅ ¹ | ❌ |
| Voice: "What are my tasks in `<app>`" (assistant speaks the list) | ✅ ¹ | ❌ |
| Custom app-defined actions (any domain) | ✅ custom intent in Runner → `onAction` ¹ | ✅ custom shortcut → `onAction` |
| Shortcuts app / automations | ✅ | — |
| Siri phrase suggestions (`AppShortcutsProvider`) | ✅ | — |
| Confirmation prompts before a handler commits | ✅ iOS 26+ (`requestChoice`) | ❌ |
| Donations: learn from in-app actions ([Donations](#donations)) | ✅ `IntentDonationManager` (task preset and custom actions) | ✅ `reportShortcutUsed` |
| Launcher shortcuts (launch into the app) | - | ✅ `ShortcutManagerCompat.pushDynamicShortcut` |
| Pinned home screen shortcuts ([Pinned shortcuts](#pinned-shortcuts-android)) | - | ✅ `ShortcutManagerCompat.requestPinShortcut` |
| AppFunctions (assistant-invokable in-app functions) | - | 🚧 planned: `androidx.appfunctions` reached 1.0.0 in November 2026 but needs the KSP compiler in the host app; the stub (`appfunctions/AppFunctionsIntegration.kt`) documents the wiring |

¹ Works even from a **cold start** (app process not running) once the
one-line headless-engine callback is configured — see
[Cold start](#cold-start). Without it, intents require the app process to be
alive (foreground or suspended).

SiriKit custom intents are deliberately not used — App Intents is the modern
replacement (SiriKit intents are deprecated as of iOS 26).

## Quick start

```yaml
dependencies:
  flutter_assistant_intents: ^1.0.0
```

Register handlers early in startup (they must be in place before an intent
arrives) and refresh shortcut donations:

```dart
import 'package:flutter_assistant_intents/flutter_assistant_intents.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  AssistantIntents.instance.registerHandlers(
    AssistantIntentHandlers(
      onAddTask: (request) async {
        final task = await repository.create(request.title, due: request.dueDate);
        return AssistantTaskResult.success(
          message: "Added '${request.title}' to your list.",
          taskId: task.id,
        );
      },
      onCompleteTask: (request) async {
        final task = await repository.findByTitle(request.title);
        if (task == null) {
          return AssistantTaskResult.failure(
            "I couldn't find a task called '${request.title}'.",
          );
        }
        await repository.complete(task.id);
        return AssistantTaskResult.success(message: "Completed '${task.title}'.");
      },
      onQueryTasks: (request) async => request.filter == TaskQueryFilter.today
          ? repository.dueToday()
          : repository.allOpen(),
    ),
  );

  unawaited(AssistantIntents.instance.updateShortcuts());
  runApp(const MyApp());
}
```

All handlers are optional (register at least one). Rules of thumb:

- Handlers should **never throw** — return `AssistantTaskResult.failure('…')`
  with a short, speakable sentence. Thrown errors are converted into a
  generic failure and reported via `FlutterError.reportError`.
- When the user is logged out, return a friendly failure like
  `"Please open the app and sign in first."`.
- `result.message` is spoken by Siri verbatim — keep it short and free of
  technical detail.

## Generic actions — expose any app domain

Register a single `onAction` handler and dispatch on your own action ids:

```dart
AssistantIntents.instance.registerHandlers(
  AssistantIntentHandlers(
    onAction: (request) async => switch (request.action) {
      'order_coffee' => await _orderCoffee(request.parameters['size'] as String?),
      'clear_completed' => await _clearCompleted(),
      _ => const AssistantTaskResult.failure('Unknown action.'),
    },
  ),
);
```

**Android** — publish custom shortcuts entirely from Dart:

```dart
await AssistantIntents.instance.updateShortcuts(
  androidShortcuts: const AndroidShortcutsConfig(
    publishTaskShortcuts: false, // skip the task preset if you don't need it
    customShortcuts: [
      AndroidCustomShortcut(
        id: 'coffee',
        action: 'order_coffee',
        shortLabel: 'Coffee',
        longLabel: 'Order a coffee',
        icon: 'ic_shortcut_coffee', // optional drawable/mipmap in your app
      ),
    ],
  ),
);
```

`icon` names a drawable (or mipmap) resource of the host app; a missing or
unknown name falls back to the plugin's generic action icon. Because the
resource is referenced only by name, keep it from the release resource
shrinker, e.g. in `android/app/src/main/res/raw/keep.xml`:

```xml
<resources xmlns:tools="http://schemas.android.com/tools"
    tools:keep="@drawable/ic_shortcut_coffee" />
```

**iOS** — declare one small intent per action in your Runner target (this is
where the Siri phrases live; the logic stays in Dart):

```swift
import AppIntents
import flutter_assistant_intents

@available(iOS 16.0, *)
struct OrderCoffeeIntent: AppIntent {
    static var title: LocalizedStringResource = "Order Coffee"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Size")
    var size: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let result = try await AssistantIntentBridge.shared.performAction(
            id: "order_coffee",
            parameters: ["size": size as Any]
        )
        return .result(dialog: IntentDialog(
            stringLiteral: result.message ?? (result.success ? "Done." : "Sorry, that failed.")
        ))
    }
}

@available(iOS 16.0, *)
struct MyAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OrderCoffeeIntent(),
            phrases: ["Order a coffee in \(.applicationName)"],
            shortTitle: "Order Coffee",
            systemImageName: "cup.and.saucer"
        )
    }
}
```

See [`example/ios/Runner/AppDelegate.swift`](example/ios/Runner/AppDelegate.swift)
for a complete, working declaration.

## Confirmation prompts (iOS 26+)

Before doing something destructive, a handler can ask instead of answering.
Return `AssistantTaskResult.needsConfirmation`: the assistant speaks the
question, offers the options, and calls the **same handler again** with the
picked option in `request.choice`.

```dart
AssistantIntents.instance.registerHandlers(
  AssistantIntentHandlers(
    onAction: (request) async {
      if (request.action != 'clear_completed') {
        return const AssistantTaskResult.failure('Unknown action.');
      }

      // First pass: nothing chosen yet, so ask.
      if (request.choice == null) {
        return const AssistantTaskResult.needsConfirmation(
          dialog: 'Delete all completed tasks?',
          options: [
            AssistantChoice(
              id: 'delete',
              title: 'Delete them',
              style: AssistantChoiceStyle.destructive,
            ),
            AssistantChoice.cancel,
          ],
          fallbackMessage: 'Open the app to clear your completed tasks.',
        );
      }

      // Second pass: act on what the user picked.
      if (request.choice == 'cancel') {
        return const AssistantTaskResult.success(message: 'Nothing deleted.');
      }
      await repository.clearCompleted();
      return const AssistantTaskResult.success(message: 'All clear.');
    },
  ),
);
```

Nothing happens between the two calls: deciding what a choice means is the
handler's job.

**Where prompts are unavailable** (iOS below 26, or an Android shortcut) the
action stays **unperformed** and the assistant speaks `fallbackMessage`. That
is the safe default for the destructive operations this is meant for, so
write a fallback that tells the user where to finish the job.

A single intent run resolves at most 3 confirmation rounds, so a handler that
keeps asking cannot trap the user in a loop.

### Custom intents

Host apps that declare their own intents opt in with one conformance and one
argument:

```swift
struct ClearCompletedIntent: AppIntent, AppIntentConfirming {
    static var title: LocalizedStringResource = "Clear Completed"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let payload = try await AssistantIntentBridge.shared.performAction(
            id: "clear_completed",
            confirming: self
        )
        return .result(dialog: IntentDialog(stringLiteral: payload.message ?? ""))
    }
}
```

## Donations

Assistants get better at suggesting an action when they see the user do it.
After the user completes an action **in your own UI** (not from an assistant
handler, which the system records already), tell the platform:

```dart
// e.g. after the user saved a task from your compose screen
await AssistantIntents.instance.donateAddTask(
  title: task.title,
  dueDate: task.dueDate,
);
await AssistantIntents.instance.donateCompleteTask(title: task.title);
await AssistantIntents.instance.donateQueryTasks(filter: TaskQueryFilter.today);

// Android: a custom shortcut's action happened in-app
await AssistantIntents.instance.reportAndroidShortcutUsed('coffee');

// Generic action layer: the user ordered a coffee from your own UI
await AssistantIntents.instance.donateAction(
  'order_coffee',
  parameters: {'size': 'large'},
);
```

| Call | iOS | Android |
|---|---|---|
| `donateAddTask` | donates `AddTaskIntent` with the values | reports the "Add task" shortcut used |
| `donateCompleteTask` | donates `CompleteTaskIntent` | no-op (no matching shortcut) |
| `donateQueryTasks` | donates `QueryTasksIntent` with the filter | reports "Today" used (`today` filter only) |
| `reportAndroidShortcutUsed(id)` | no-op | reports that shortcut used |
| `donateAction(action, parameters:)` | donates the custom intent bound to `action` | reports every plugin shortcut bound to `action` used |

On iOS, donations feed Siri Suggestions, Spotlight and the Lock Screen; on
Android, launcher ranking and shortcut predictions (and Google surfaces when
the host adds `androidx.core:core-google-shortcuts`).

### Donating custom actions

`donateAction` resolves to `true` when something was donated or reported,
and to `false` when nothing is bound to the action (or the platform has no
implementation). Intents generated from `assistant_intents.yaml` are bound
automatically, with `parameters` filled into their `@Parameter`s. A
hand-written intent in your Runner binds itself once at startup, e.g. in
`AppDelegate.application(_:didFinishLaunchingWithOptions:)`:

```swift
AssistantIntentBridge.shared.registerDonation(forAction: "order_coffee") { parameters in
    var intent = OrderCoffeeIntent()
    intent.size = parameters["size"] as? String
    _ = try await IntentDonationManager.shared.donate(intent: intent)
}
```

A closure registered this way wins over the generated one for the same
action. A generated intent with a required (`optional: false`) parameter
throws `PlatformShortcutException` when `parameters` lacks it.

Blank titles or ids throw `ArgumentError`; a failing native donation throws
`PlatformShortcutException`. Donations are best-effort, so a fire-and-forget
`unawaited(...)` is fine where you don't want to handle errors.

## Code generation — intents from YAML

Instead of hand-writing the Swift declarations, declare everything in
`assistant_intents.yaml` and let the tool generate both sides (like `intl` /
`build_runner` codegen):

```bash
dart run flutter_assistant_intents:generate --init   # writes a starter assistant_intents.yaml
dart run flutter_assistant_intents:generate          # (re)generates after every edit
```

```yaml
# assistant_intents.yaml
task_preset: package   # package (plugin built-ins, iOS 17+) | wrappers (generated into Runner, iOS 16+) | none

actions:
  - id: order_coffee
    title: Order Coffee
    short_title: Coffee
    system_image: cup.and.saucer
    phrases:
      - "Order a coffee in ${app}"     # ${app} = the required app-name token
    parameters:
      - name: size
        type: string        # string | int | double | bool
        optional: true
        dialog: Which size?
    android_shortcut:
      short_label: Coffee
      long_label: Order a coffee
      icon: ic_shortcut_coffee   # optional, see AndroidCustomShortcut.icon
```

The generator writes:

- **`ios/Runner/AssistantIntents.g.swift`** — one `AppIntent` per action
  (typed `@Parameter`s calling your Dart `onAction`, with
  [confirmation prompts](#confirmation-prompts-ios-26) and
  [`donateAction`](#donating-custom-actions) support built in), an
  `AppShortcutsProvider` with your Siri phrases, and the task-preset intents
  (`wrappers`) or the `AppIntentsPackage` re-export (`package`). The file is
  **registered in `project.pbxproj` automatically** (idempotent; Xcode
  synchronized-group projects need no registration).
- **`lib/assistant_intents.g.dart`** — an action-id constant per action and
  a ready `generatedAndroidShortcuts` config:

```dart
AssistantIntents.instance.registerHandlers(
  AssistantIntentHandlers(
    onAction: (request) async => switch (request.action) {
      orderCoffeeAction => await _orderCoffee(request.parameters),
      _ => const AssistantTaskResult.failure('Unknown action.'),
    },
  ),
);
await AssistantIntents.instance.updateShortcuts(
  androidShortcuts: generatedAndroidShortcuts,
);
```

`task_preset: wrappers` generates the AddTask/CompleteTask/QueryTasks intents
directly into your Runner — use it when you need iOS 16.x or hit the
framework metadata-extraction caveat. The config validates Apple's rules
(app-name token in every phrase, max 10 App Shortcuts) at generation time.

**Cleanup & safety rules:**

- Generated files are marked with a `// GENERATED by … — DO NOT EDIT` header
  and are **fully rewritten on every run** — actions removed from the YAML
  disappear from Swift, Siri phrases and Dart automatically; nothing piles up.
- If you change the `output:` paths, the previous files are deleted and
  de-registered from `project.pbxproj` — but **only files still carrying the
  GENERATED marker**. A hand-written file sitting at an old output path is
  never touched (the tool prints a note and leaves it alone).
- **Never hand-edit the `.g.` files** — edits are lost on the next run. Your
  own additional `AppIntent`s belong in separate Swift files (e.g. in
  `AppDelegate.swift` or your own file); the generator neither overwrites nor
  deletes anything outside its two declared outputs.

## iOS setup (host app)

The plugin requires **iOS 16.0+** (set `platform :ios, '16.0'` in your
Podfile and the Runner deployment target).

App Intents metadata is extracted from the **app target** at build time.
Intents defined inside this plugin (a library) are only discovered when the
host app re-exports them through an `AppIntentsPackage` (current SDKs mark
the protocol iOS 17.0+). Add this once to your Runner target:

```swift
import AppIntents
import flutter_assistant_intents

@available(iOS 17.0, *)
struct RunnerAppIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [FlutterAssistantIntentsPackage.self]
    }
}
```

> **iOS 16.x caveat:** the `AppIntentsPackage` re-export requires iOS 17.
> To surface the built-in intents on iOS 16 devices, declare thin wrapper
> intents in the Runner target that call the plugin's public
> `AssistantIntentBridge` — the wrappers live in the app target, so metadata
> extraction sees them on any iOS 16 device.

> **`use_frameworks!` / release-build caveat:** metadata extraction from
> intents living in an embedded framework has known gaps in some
> release/TestFlight configurations. If the built-in intents don't appear in
> the Shortcuts app of a release build, declare thin wrapper intents in the
> Runner (same pattern as above) — wrappers in the app target are always
> extracted. Custom intents you declare via the generic action layer live in
> the Runner already and are unaffected.

### Cold start

Intents run in the app process (`openAppWhenRun = false`) and are fulfilled
by your Dart handlers, so the Flutter engine must be running. When Siri runs
an intent while the process is cold, the plugin can **boot a headless
Flutter engine** — enable it with one call in
`application(_:didFinishLaunchingWithOptions:)`:

```swift
FlutterAssistantIntentsPlugin.setPluginRegistrantCallback { engine in
    GeneratedPluginRegistrant.register(with: engine)
}
```

By default the headless engine runs your `main()`. If your `main()` does
work that is unsafe without UI (or you want a faster boot), point it at a
dedicated entrypoint that only registers the handlers:

```swift
FlutterAssistantIntentsPlugin.setPluginRegistrantCallback(entrypoint: "assistantMain") { engine in
    GeneratedPluginRegistrant.register(with: engine)
}
```

```dart
@pragma('vm:entry-point')
void assistantMain() {
  WidgetsFlutterBinding.ensureInitialized();
  registerMyAssistantHandlers(); // same registration main() uses
}
```

Without the callback, cold-start intents answer *"Please open the app first,
then try again."* (the plugin waits up to 5 seconds for `registerHandlers`
and a further 10 seconds for each handler reply — it never hangs Siri).
Either way: **register handlers as early as possible** so warm/background
launches always succeed.

## Android setup (host app)

No manifest changes are required for dynamic shortcuts. Call
`updateShortcuts()` on startup (pass localized labels):

```dart
await AssistantIntents.instance.updateShortcuts(
  androidShortcuts: const AndroidShortcutsConfig(
    addTaskLabel: 'Add task',
    queryTodayLabel: 'Today',
  ),
);
```

Notes:

- Shortcuts are published with `pushDynamicShortcut` (additive) — the plugin
  **never touches shortcuts your app publishes itself**.
- `updateShortcuts()` keeps the launcher in sync with the config: a plugin
  shortcut you drop from `customShortcuts` (or the task preset after
  `publishTaskShortcuts: false`) is removed on the next call.
- Custom shortcut ids must be non-blank and unique, and must not start with
  the reserved `flutter_assistant_intents.` prefix. Debug builds print a
  warning for entries that break this (Android skips or overwrites them).
- Keep short labels under ~10 characters; launchers truncate longer ones.
- Labels are supplied from Dart, so **re-call `updateShortcuts()` after a
  locale change** to re-publish translated labels.
- To surface the shortcuts on Google surfaces (Assistant/Gemini "shortcuts"
  suggestions), add `androidx.core:core-google-shortcuts` to your app —
  donation then happens automatically for pushed shortcuts. The plugin does
  not impose that dependency.

Tapping a shortcut launches (or resumes) the app with an intent extra that
the plugin converts into the same Dart handler calls:

- **Add task** → `onAddTask` with an **empty title** (shortcuts cannot carry
  free-form text) — treat it as "open the add-task flow".
- **Today** → `onQueryTasks` with `TaskQueryFilter.today` — navigate to your
  today view.
- **Custom shortcut** → `onAction` with the shortcut's `action` id.

If your `MainActivity` overrides `onNewIntent`, keep calling
`super.onNewIntent(intent)` so plugin listeners receive it (the default
`FlutterActivity` already does).

## Pinned shortcuts (Android)

Let the user put a custom shortcut on the home screen, e.g. from a "Pin to
home screen" button:

```dart
const coffee = AndroidCustomShortcut(
  id: 'coffee',
  action: 'order_coffee',
  shortLabel: 'Coffee',
);
if (await AssistantIntents.instance.canRequestPinAndroidShortcut()) {
  final accepted =
      await AssistantIntents.instance.requestPinAndroidShortcut(coffee);
  // accepted: the launcher shows its confirmation dialog.
}
```

Tapping the pinned shortcut runs `onAction` with its `action`, like the
dynamic shortcut. Use the same `id` as in `customShortcuts` to keep both in
sync: `updateShortcuts()` updates the pinned copy's labels, and dropping it
from the config does not unpin it (only the user can).

Both calls resolve to `false` on iOS and wherever the launcher cannot pin.
Below Android 8.0 pinning goes through the legacy install broadcast, which
also needs `<uses-permission
android:name="com.android.launcher.permission.INSTALL_SHORTCUT" />` in the
app manifest. Blank ids or actions, and ids with the reserved
`flutter_assistant_intents.` prefix, throw `ArgumentError`.

## API surface

| Symbol | Purpose |
|---|---|
| `AssistantIntents.instance` | Entry point (singleton) |
| `registerHandlers(AssistantIntentHandlers)` | Wire your app's logic (all handlers optional, min. one) |
| `updateShortcuts({AndroidShortcutsConfig})` | Refresh platform shortcut donations (no-op-safe everywhere) |
| `donateAddTask` / `donateCompleteTask` / `donateQueryTasks` | Teach the system an action the user did in-app ([Donations](#donations)) |
| `reportAndroidShortcutUsed(id)` | Android shortcut usage signal (iOS no-op) |
| `donateAction(action, parameters:)` | Donation for a custom action ([Donating custom actions](#donating-custom-actions)) |
| `canRequestPinAndroidShortcut()` / `requestPinAndroidShortcut(shortcut)` | Pin a custom shortcut to the Android home screen ([Pinned shortcuts](#pinned-shortcuts-android)) |
| `AddTaskRequest` | `title`, `dueDate?`, `notes?` |
| `CompleteTaskRequest` | `title` (resolve fuzzily in your app) |
| `QueryTasksRequest` | `filter` (`TaskQueryFilter.today` / `.all`) |
| `AssistantActionRequest` | `action` id + `parameters` map (generic layer) |
| `AssistantTask` | `id`, `title`, `dueDate?`, `isCompleted` |
| `AssistantTaskResult` | `.success(message:, taskId:)` / `.failure(message)` / `.needsConfirmation(dialog:, options:)` |
| `AssistantChoice` / `AssistantChoiceStyle` | One option of a confirmation prompt (`normal`, `destructive`, `cancel`) |
| `AndroidShortcutsConfig` / `AndroidCustomShortcut` | Android shortcut labels + custom shortcuts (optional `icon`) |

## Example

See [`example/`](example/lib/main.dart) for a runnable app using both the
task preset and the generic action layer.

## License

MIT
