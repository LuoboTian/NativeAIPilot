#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import UIKit

/// Objective-C registrations use the same weak roots and exact paths as Swift.
@MainActor @objc(NAPPilotRuntimeObject)
public final class ObjectiveCRuntimeObject: NSObject {
    fileprivate let root: PilotRuntimeObject

    @objc(initWithObject:allowedPaths:)
    public init(object: NSObject, allowedPaths: Set<String>?) {
        root = PilotRuntimeObject(object, allowed: allowedPaths)
    }

    /// Return a live projection. Capture the owner weakly in the provider.
    @objc(initWithAllowedPaths:provider:)
    public init(allowedPaths: Set<String>?, provider: @escaping () -> NSObject?) {
        root = PilotRuntimeObject(allowed: allowedPaths, value: provider)
    }
}

/// Retain the session in the QA host and start/stop it on the main thread.
@MainActor @objc(NAPPilotDebugSession)
public final class ObjectiveCDebugSession: NSObject {
    private let session: PilotDebugSession
    private var task: Task<Void, Never>?

    @objc(initWithModules:authorize:)
    public init(modules: PilotModules, authorize: @escaping (String) -> Bool) {
        session = PilotDebugSession(modules: modules, authorize: authorize)
    }

    @objc(initWithModules:authorize:allowedControls:revision:)
    public init(modules: PilotModules, authorize: @escaping (String) -> Bool,
                allowedControls: Set<String>, revision: @escaping () -> String) {
        session = PilotDebugSession(modules: modules, authorize: authorize) { window in
            .uiKit(window, allowed: allowedControls, revision: revision())
        }
    }

    @objc(initObservingObject:named:)
    public convenience init(observing object: NSObject, named name: String) {
        self.init(observing: [name: ObjectiveCRuntimeObject(object: object, allowedPaths: nil)],
                  authorize: nil)
    }

    @objc(initObserving:authorize:)
    public init(observing objects: [String: ObjectiveCRuntimeObject],
                authorize: ((String) -> Bool)?) {
        session = PilotDebugSession(observing: objects.mapValues(\.root),
                                    authorize: authorize ?? { _ in true })
    }

    /// Explicit opt-in to UIKit interaction. Automatic state still requires
    /// permission to inspect and read the model.
    @objc(initWithObjects:authorize:allowedControls:revision:)
    public init(objects: [String: ObjectiveCRuntimeObject], authorize: @escaping (String) -> Bool,
                allowedControls: Set<String>, revision: @escaping () -> String) {
        let roots = objects.mapValues(\.root)
        session = PilotDebugSession(authorize: { method in
            guard authorize(method) else { return false }
            if method.hasPrefix("state.") {
                return authorize("runtime.inspect") && authorize("runtime.read")
            }
            return true
        }, state: { try PilotRuntimeObject.capture(roots) }, runtime: roots) { window in
            .uiKit(window, allowed: allowedControls, revision: revision())
        }
    }

    @objc(initWithSurface:authorize:revision:)
    public init(surface: PilotSurface, authorize: @escaping (String) -> Bool,
                revision: @escaping () -> String) {
        session = PilotDebugSession(authorize: authorize) { window in
            surface.page(in: window, revision: revision())
        }
    }

    @objc public func start() { start(completion: nil) }

    @objc(recordModule:event:correlation:)
    @discardableResult
    public func record(module: String, event: PilotModuleEvent, correlation: UUID) -> Bool {
        guard let event = PilotModuleEvent(rawValue: event.rawValue) else { return false }
        return session.record(module: module, event: event, correlation: correlation)
    }

    @objc(startWithCompletion:)
    public func start(completion: (() -> Void)?) {
        guard task == nil else { completion?(); return }
        task = Task { [session] in
            defer { completion?() }
            guard !Task.isCancelled else { return }
            do { try await session.connect() }
            catch { session.stop() }
        }
    }

    @objc public func stop() {
        task?.cancel()
        session.stop()
    }

    deinit { task?.cancel() }
}
#endif
