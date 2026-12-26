#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import UIKit

extension CGRect {
    var pilotCoordinates: [String: CGFloat] {
        ["x": minX, "y": minY, "width": width, "height": height]
    }
}

/// Approve one audited, opaque container. Everything outside it is excluded.
/// Labels and button titles inside it must be public unless explicitly masked.
@MainActor @objc(NAPPilotSurface)
public final class PilotSurface: NSObject {
    private weak var root: UIView?
    private let masked: Set<String>
    private let inputs: Set<String>
    private let back: String?
    private let authorize: ((UIWindow) -> Bool)?

    @objc(initWithContainer:masked:inputs:back:allowCapture:)
    public init(container: UIView, masked: Set<String>, inputs: Set<String> = [],
                back: String? = nil, allowCapture: ((UIWindow) -> Bool)? = nil) {
        self.root = container
        self.masked = masked
        self.inputs = inputs
        self.back = back
        self.authorize = allowCapture
    }

    public func page(in window: UIWindow, revision: String) -> PilotPage {
        var page = PilotPage(revision: revision, nodes: [])
        guard let root, root !== window, root.window === window, window.isKeyWindow else {
            page.failure = "denied"
            return page
        }
        window.layoutIfNeeded()
        var crop = window.bounds
        var safe = root.clipsToBounds && root.backgroundColor?.cgColor.alpha == 1
        var ancestor: UIView? = root
        while let view = ancestor {
            guard !view.isHidden, view.alpha > 0.01 else { page.failure = "inactive"; return page }
            if view.clipsToBounds || view === root {
                crop = crop.intersection(view.convert(view.bounds, to: window))
            }
            if !view.transform.isIdentity || view.alpha < 1 || view.layer.animationKeys()?.isEmpty == false {
                safe = false
            }
            if let parent = view.superview, let index = parent.subviews.firstIndex(of: view) {
                // A different overlay can make an otherwise valid capture misleading.
                for sibling in parent.subviews.dropFirst(index + 1)
                    where !sibling.isHidden && sibling.alpha > 0.01 &&
                    sibling.convert(sibling.bounds, to: window).intersects(crop) { safe = false }
            }
            ancestor = view.superview
        }
        guard !crop.isEmpty, !crop.isInfinite else { page.failure = "inactive"; return page }
        // A non-interactive overlay can hide a control without intercepting UIKit hit tests.
        func covered(_ target: UIView, at point: CGPoint) -> Bool {
            var cursor = target
            while let parent = cursor.superview {
                guard let index = parent.subviews.firstIndex(of: cursor) else { return true }
                for sibling in parent.subviews.dropFirst(index + 1)
                    where !sibling.isHidden && sibling.alpha > 0.01 &&
                    sibling.convert(sibling.bounds, to: window).contains(point) { return true }
                cursor = parent
            }
            return false
        }
        var nodes = [PilotNode]()
        var masks = [CGRect]()
        var count = 0
        var overflow = false
        func walk(_ view: UIView, _ clip: CGRect, _ path: String, _ depth: Int) {
            guard !overflow, !view.isHidden, view.alpha > 0.01 else { return }
            count += 1
            guard count <= 512, depth <= 20 else { overflow = true; return }
            let bounds = view.convert(view.bounds, to: window)
            let frame = bounds.intersection(clip)
            if !view.transform.isIdentity || view.layer.animationKeys()?.isEmpty == false ||
                view.layer.shadowOpacity > 0 { safe = false }
            let name = view.accessibilityIdentifier
            let id = name ?? "auto." + path
            let sensitive = name.map(masked.contains) == true || view is UITextField || view is UITextView
            if sensitive {
                if !view.clipsToBounds { safe = false }
                if !frame.isEmpty { masks.append(frame.insetBy(dx: -2, dy: -2).integral) }
                if name.map(masked.contains) == true { return }
            }
            if frame.isEmpty && view.clipsToBounds { return }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let hit = frame.isEmpty ? nil : window.hitTest(center, with: nil)
            let reachable = (hit === view || hit?.isDescendant(of: view) == true) && !covered(view, at: center)
            func append(_ node: PilotNode) {
                guard !frame.isEmpty else { return }
                var item = node.located(in: frame)
                item.control = view
                nodes.append(item)
            }
            if let field = view as? UITextField {
                guard let name, inputs.contains(name), !field.isSecureTextEntry,
                      field.textContentType == nil, field.isEnabled else { return }
                append(PilotNode(id, role: "textbox", label: "", enabled: reachable, operation: .input) {
                    [weak field] text in
                    guard let field, !field.isSecureTextEntry, field.textContentType == nil else { return false }
                    field.text = text
                    field.sendActions(for: .editingChanged)
                    return true
                })
                return
            }
            if view is UITextView { return }
            if let button = view as? UIButton {
                if button.subviews.contains(where: { $0 !== button.titleLabel && !$0.isHidden }) { safe = false }
                let enabled = reachable && button.isEnabled
                let label = button.currentTitle ?? ""
                if id == back {
                    append(PilotNode(id, role: "button", label: label, enabled: enabled, operation: .back) {
                        [weak button] _ in
                        guard let button else { return false }
                        button.sendActions(for: .touchUpInside)
                        return true
                    })
                } else {
                    append(PilotNode(id, role: "button", label: label, enabled: enabled,
                                     selected: button.isSelected) { [weak button] in
                        button?.sendActions(for: .touchUpInside)
                    })
                }
                return
            }
            if let label = view as? UILabel {
                if !label.subviews.isEmpty { safe = false }
                append(PilotNode(id, role: "label", label: label.text ?? ""))
                return
            }
            if let scroll = view as? UIScrollView {
                append(PilotNode(id, role: "scroll", label: "", enabled: reachable && scroll.isScrollEnabled,
                                 operation: .scroll) { [weak scroll] direction in
                    guard let scroll, !scroll.isDragging, !scroll.isDecelerating else { return false }
                    let minY = -scroll.adjustedContentInset.top
                    let maxY = max(minY, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
                    let y = scroll.contentOffset.y
                    let step = scroll.bounds.height * (direction == "down" ? 0.9 : -0.9)
                    let next = max(minY, min(maxY, y + step))
                    guard next != y else { return false }
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: next), animated: false)
                    return true
                })
            } else if view !== root && type(of: view) != UIView.self && !(view is UIStackView) {
                safe = false
                return
            }
            if !(view is UIScrollView) {
                let children = Set(view.subviews.map { ObjectIdentifier($0.layer) })
                if view.layer.contents != nil || view.layer.sublayers?.contains(where: {
                    !children.contains(ObjectIdentifier($0))
                }) == true { safe = false }
            }
            for (index, child) in view.subviews.enumerated() {
                walk(child, view.clipsToBounds ? frame : clip, path + "." + String(index), depth + 1)
            }
        }
        walk(root, crop, "0", 0)
        guard !overflow else { page.failure = "invalidSnapshot"; return page }
        page = PilotPage(revision: revision, nodes: nodes)
        if let authorize, authorize(window) {
            page.capture = { [weak window, weak root] in
                guard let window, let root, root.window === window, authorize(window)
                else { return ["error": "denied"] }
                guard safe, window.isKeyWindow, !window.isHidden,
                      window.windowScene?.windows.contains(where: {
                          $0 !== window && !$0.isHidden && $0.alpha > 0 && $0.windowLevel >= window.windowLevel
                      }) == false else { return ["error": "unsafeCapture"] }
                return Self.render(root, in: window, crop: crop, masks: masks)
            }
        }
        return page
    }

    private static func render(_ root: UIView, in window: UIWindow, crop: CGRect, masks: [CGRect]) -> [String: Any] {
        let bounds = window.bounds
        guard bounds.origin == .zero, bounds.width > 0, bounds.height > 0,
              max(bounds.width, bounds.height) <= 2048 else { return ["error": "unsafeCapture"] }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.preferredRange = .standard
        for scale: CGFloat in [1, 0.5] {
            format.scale = scale
            let png = UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { renderer in
                let ctx = renderer.cgContext
                ctx.setFillColor(UIColor.black.cgColor)
                ctx.fill(bounds)
                ctx.saveGState()
                ctx.clip(to: crop)
                let origin = root.convert(CGPoint.zero, to: window)
                ctx.translateBy(x: origin.x, y: origin.y)
                root.layer.render(in: ctx)
                ctx.restoreGState()
                ctx.setFillColor(UIColor.black.cgColor)
                for rect in masks { ctx.fill(rect) }
            }
            if png.count <= 131072 {
                return ["png": png.base64EncodedString(), "scale": scale, "window": bounds.pilotCoordinates,
                        "maskCount": masks.count, "mimeType": "image/png"]
            }
        }
        return ["error": "imageTooLarge"]
    }
}
#endif
