import Flutter
import UIKit

public class FlutterAssistantIntentsPlugin: NSObject, FlutterPlugin {

    private static let channelName = "tech.ravenlab/flutter_assistant_intents"

    /// Enables **cold-start** intent handling: when Siri runs an intent while
    /// the app process has no Flutter engine, the plugin boots a headless
    /// `FlutterEngine` running [entrypoint] and hands it to [callback] so the
    /// host can register its plugins. Call once, early in
    /// `application(_:didFinishLaunchingWithOptions:)`:
    ///
    /// ```swift
    /// FlutterAssistantIntentsPlugin.setPluginRegistrantCallback { engine in
    ///     GeneratedPluginRegistrant.register(with: engine)
    /// }
    /// ```
    ///
    /// [entrypoint] defaults to `"main"`. If your `main()` does work that is
    /// unsafe without UI, point it at a dedicated top-level function (mark it
    /// `@pragma('vm:entry-point')` in Dart) that only registers the assistant
    /// handlers.
    ///
    /// Without this callback the plugin cannot register plugins on a new
    /// engine, so cold-start intents answer "Please open the app first."
    public static func setPluginRegistrantCallback(
        entrypoint: String = "main",
        _ callback: @escaping (FlutterEngine) -> Void
    ) {
        AssistantIntentBridge.shared.configureHeadlessBoot(
            entrypoint: entrypoint,
            registrant: callback
        )
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: channelName,
            binaryMessenger: registrar.messenger()
        )
        let instance = FlutterAssistantIntentsPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        AssistantIntentBridge.shared.attach(channel: channel)
        // Handshake for the boot race: if the Dart side registered its
        // handlers before this plugin attached (headless engine start),
        // 'handlers.registered' was sent into the void — ask directly.
        channel.invokeMethod("handlers.sync", arguments: nil) { response in
            if let ready = response as? Bool, ready {
                AssistantIntentBridge.shared.markHandlersRegistered()
            }
        }
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "handlers.registered":
            AssistantIntentBridge.shared.markHandlersRegistered()
            result(nil)

        case "shortcuts.update":
            // Android publishes dynamic shortcuts here; on iOS the App
            // Shortcuts are static metadata, we only refresh parameter-based
            // phrase suggestions.
            if #available(iOS 16.0, *) {
                AssistantShortcuts.updateAppShortcutParameters()
            }
            result(nil)

        case "donations.addTask", "donations.completeTask", "donations.queryTasks":
            donate(call, result: result)

        case "shortcuts.reportUsed":
            // Android-only concept; host-declared iOS intents donate from Swift.
            result(nil)

        case "donations.action":
            donateAction(call, result: result)

        case "shortcuts.isPinSupported", "shortcuts.requestPin":
            // iOS has no app-initiated home screen shortcuts.
            result(false)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func donateAction(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any] ?? [:]
        guard let action = arguments["action"] as? String else {
            result(false)
            return
        }
        let parameters = arguments["parameters"] as? [String: Any] ?? [:]
        Task {
            do {
                let donated = try await AssistantActionDonations.shared.donate(
                    action: action,
                    parameters: parameters
                )
                DispatchQueue.main.async { result(donated) }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(
                        code: "donation_failed",
                        message: error.localizedDescription,
                        details: nil
                    ))
                }
            }
        }
    }

    private func donate(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard #available(iOS 16.0, *) else {
            result(nil)
            return
        }
        let arguments = call.arguments as? [String: Any] ?? [:]
        let method = call.method
        Task {
            do {
                switch method {
                case "donations.addTask":
                    try await AssistantDonations.donateAddTask(arguments)
                case "donations.completeTask":
                    try await AssistantDonations.donateCompleteTask(arguments)
                default:
                    try await AssistantDonations.donateQueryTasks(arguments)
                }
                DispatchQueue.main.async { result(nil) }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(
                        code: "donation_failed",
                        message: error.localizedDescription,
                        details: nil
                    ))
                }
            }
        }
    }
}
