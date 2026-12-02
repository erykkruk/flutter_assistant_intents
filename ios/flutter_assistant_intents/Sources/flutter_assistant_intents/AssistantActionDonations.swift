import Foundation

/// Implemented by the Swift file `dart run flutter_assistant_intents:generate`
/// writes into the Runner, so `donateAction` can donate generated intents
/// without any setup. The plugin finds the class by its Objective-C name,
/// `FlutterAssistantIntentsGeneratedDonations`, the first time a Dart
/// `donateAction` call arrives.
@objc public protocol AssistantGeneratedDonations {
    /// Registers a donation closure for every generated custom intent.
    static func registerDonations()
}

/// Donates an app-defined intent filled from the `parameters` sent by Dart.
public typealias AssistantActionDonation = ([String: Any]) async throws -> Void

/// Error a donation closure throws when Dart did not send a value the
/// intent requires.
public enum AssistantActionDonationError: Error, LocalizedError {
    case missingParameter(String)

    public var errorDescription: String? {
        switch self {
        case .missingParameter(let name):
            return "The donation needs a value for the '\(name)' parameter."
        }
    }
}

/// Donation closures by action id, backing Dart `donateAction`.
final class AssistantActionDonations {

    static let shared = AssistantActionDonations()

    private static let generatedClassName = "FlutterAssistantIntentsGeneratedDonations"

    private let lock = NSLock()
    private var donations: [String: AssistantActionDonation] = [:]
    private var generatedLoaded = false

    private init() {}

    func register(action: String, donation: @escaping AssistantActionDonation) {
        lock.lock()
        defer { lock.unlock() }
        donations[action] = donation
    }

    /// Runs the donation registered for [action]. Returns false when there is
    /// none, which is not an error: the action may have no iOS intent.
    func donate(action: String, parameters: [String: Any]) async throws -> Bool {
        loadGeneratedDonationsOnce()
        guard let donation = donation(for: action) else { return false }
        try await donation(parameters)
        return true
    }

    private func donation(for action: String) -> AssistantActionDonation? {
        lock.lock()
        defer { lock.unlock() }
        return donations[action]
    }

    /// Hand-registered closures win: the generated file only fills in
    /// actions that have no closure yet.
    private func loadGeneratedDonationsOnce() {
        lock.lock()
        let shouldLoad = !generatedLoaded
        generatedLoaded = true
        let manual = donations
        lock.unlock()
        guard shouldLoad,
              let provider = NSClassFromString(Self.generatedClassName)
                as? AssistantGeneratedDonations.Type
        else { return }
        provider.registerDonations()
        lock.lock()
        donations.merge(manual) { _, manualDonation in manualDonation }
        lock.unlock()
    }
}

extension AssistantIntentBridge {
    /// Registers how to donate the host-declared intent behind [action], so
    /// Dart `AssistantIntents.instance.donateAction(action)` can tell Siri
    /// the user did it in the app. Intents generated from
    /// `assistant_intents.yaml` are registered automatically.
    ///
    /// ```swift
    /// AssistantIntentBridge.shared.registerDonation(forAction: "order_coffee") { parameters in
    ///     var intent = OrderCoffeeIntent()
    ///     intent.size = parameters["size"] as? String
    ///     _ = try await IntentDonationManager.shared.donate(intent: intent)
    /// }
    /// ```
    ///
    /// Registering the same action again replaces the previous closure.
    public func registerDonation(
        forAction action: String,
        _ donation: @escaping AssistantActionDonation
    ) {
        AssistantActionDonations.shared.register(action: action, donation: donation)
    }
}
