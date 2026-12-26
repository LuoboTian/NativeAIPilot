#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import SwiftUI
import UIKit

/// Attach anchors only to SwiftUI nodes whose semantics the host has approved.
/// No inspection of SwiftUI's private view hierarchy is required.
@MainActor public final class PilotLayout {
    private let anchors = NSMapTable<NSString, UIView>.strongToWeakObjects()
    public init() {}

    public func anchor(_ id: String) -> some View {
        Anchor(layout: self, id: id).allowsHitTesting(false).accessibilityHidden(true)
    }

    public func page(in window: UIWindow, revision: String, nodes: [PilotNode]) -> PilotPage {
        let visible = nodes.compactMap { node -> PilotNode? in
            guard let anchor = anchors.object(forKey: node.id as NSString), anchor.window === window
            else { return nil }
            let rect = anchor.convert(anchor.bounds, to: window).intersection(window.bounds)
            guard !rect.isEmpty else { return nil }
            var item = node.located(in: rect)
            item.control = anchor
            return item
        }
        return PilotPage(revision: revision, nodes: visible)
    }

    private struct Anchor: UIViewRepresentable {
        let layout: PilotLayout
        let id: String
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            return view
        }
        func updateUIView(_ view: UIView, context: Context) {
            layout.anchors.setObject(view, forKey: id as NSString)
        }
    }
}
#endif
