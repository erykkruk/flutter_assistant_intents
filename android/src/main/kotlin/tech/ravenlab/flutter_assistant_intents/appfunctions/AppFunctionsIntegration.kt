package tech.ravenlab.flutter_assistant_intents.appfunctions

/**
 * EXPERIMENTAL — NOT WIRED YET.
 *
 * Placeholder for the Android AppFunctions integration, the platform's
 * upcoming equivalent of iOS App Intents (assistant-invokable in-app
 * functions with typed parameters).
 *
 * Status as of December 2026: `androidx.appfunctions` 1.0.0 is stable
 * (released 2026-11-18). It is still not wired here: the KSP compiler has
 * to run in the host app (see the caveat below), the platform
 * `android.app.appfunctions` stack needs API 36 (Android 16), and which
 * assistants invoke app functions on which devices is still limited
 * (Gemini on selected Pixel and Galaxy devices). Wiring it in is a separate
 * decision; the stable MVP stays dynamic app shortcuts (see
 * `ShortcutsPublisher`).
 *
 * Planned wiring when the artifact stabilizes:
 * - Add `androidx.appfunctions:appfunctions` and its KSP compiler
 *   (`androidx.appfunctions:appfunctions-compiler`).
 * - Declare `@AppFunctionDeclaration` implementations for addTask / completeTask /
 *   queryTasks that forward to the existing method-channel bridge in
 *   `FlutterAssistantIntentsPlugin` (same wire contract as iOS:
 *   `intent.addTask`, `intent.completeTask`, `intent.queryTasks`).
 * - Register the generated AppFunctionService in the plugin manifest.
 *
 * Caveat: the KSP compiler runs at **host-app** compile time, so hosts will
 * need the KSP Gradle plugin and the appfunctions wiring in their own app
 * module — this cannot ship transparently inside a prebuilt plugin AAR.
 * The Dart API is already shaped for this — no Dart-side breaking changes
 * expected.
 */
internal object AppFunctionsIntegration
