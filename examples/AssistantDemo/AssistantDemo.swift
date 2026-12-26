import SwiftUI

@main
struct AssistantDemo: App {
    @StateObject private var model = StudioModel.shared

    var body: some Scene {
        WindowGroup {
            StudioScreen(model: model)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                    model.protectedDataChanged(available: false)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    model.protectedDataChanged(available: true)
                }
#if DEBUG && NAP_DEVICE_QA
                .task {
                    StudioProof.record("started")
                    await model.connectQA()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                    StudioProof.checkLock()
                }
#endif
        }
    }
}
