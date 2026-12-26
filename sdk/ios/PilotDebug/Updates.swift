#if DEBUG && (targetEnvironment(simulator) || NAP_DEVICE_QA) && os(iOS)
import UIKit

/// A single read-only baseline, independent of the one-use action snapshots.
@MainActor final class PageUpdates {
    private weak var window: UIWindow?
    private var id: String?
    private var fields = [String: [String: Any]]()
    private var bounds = CGRect.zero
    private var image: CGImage?
    private var expiration: Task<Void, Never>?
    private var expires: TimeInterval = 0

    func clear() {
        fields.removeAll()
        id = nil
        window = nil
        image = nil
        expiration?.cancel()
        expiration = nil
    }

    func delta(window current: UIWindow, nodes: [[String: Any]], revision: String, next: String,
               base: String?, capture: [String: Any]?) -> [String: Any] {
        let valid = id != nil && base == id && window === current && current.bounds == bounds
        let previous = valid ? fields : [:]
        let keys = nodes.compactMap { $0["nodeId"] as? String }
        let fresh = Dictionary(uniqueKeysWithValues: zip(keys, nodes))
        let changed = keys.compactMap { key -> [String: Any]? in
            guard let value = fresh[key] else { return nil }
            if let old = previous[key], NSDictionary(dictionary: value).isEqual(to: old) { return nil }
            return value
        }
        var reply: [String: Any] = ["reset": !valid, "snapshotId": next, "revision": revision,
            "window": current.bounds.pilotCoordinates, "order": keys, "upsert": changed,
            "removed": Set(previous.keys).subtracting(keys).sorted()]
        var nextImage: CGImage?
        if let capture {
            guard let png = capture["png"] as? String, let data = Data(base64Encoded: png),
                  let frame = UIImage(data: data)?.cgImage else {
                clear()
                return ["error": capture["error"] ?? "unsafeCapture"]
            }
            nextImage = frame
            reply["scale"] = capture["scale"]
            reply["maskCount"] = capture["maskCount"]
            reply["imageKind"] = "full"
            reply["png"] = png
            if valid, ProcessInfo.processInfo.systemUptime < expires, let image,
               let rect = Self.difference(image, frame) {
                if rect.isEmpty {
                    reply["imageKind"] = "unchanged"
                    reply.removeValue(forKey: "png")
                } else if let crop = frame.cropping(to: rect),
                          let patch = UIImage(cgImage: crop).pngData(), patch.count < data.count {
                    reply["imageKind"] = "patch"
                    reply["rect"] = rect.pilotCoordinates
                    reply["png"] = patch.base64EncodedString()
                }
            }
        }
        guard let bytes = try? JSONSerialization.data(withJSONObject: reply), bytes.count <= 253952
        else { clear(); return ["error": "inventoryTooLarge"] }
        clear()
        id = next
        fields = fresh
        window = current
        bounds = current.bounds
        image = nextImage
        if nextImage != nil {
            expires = ProcessInfo.processInfo.systemUptime + 10
            expiration = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if !Task.isCancelled { self?.image = nil }
            }
        }
        return reply
    }

    // Compare only the already masked frames, in top-left pixel coordinates.
    private static func difference(_ a: CGImage, _ b: CGImage) -> CGRect? {
        let w = a.width, h = a.height
        guard w == b.width, h == b.height, w <= 2048, h <= 2048 else { return nil }
        func pixels(_ frame: CGImage) -> CGContext? {
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 4*w, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: info) else { return nil }
            ctx.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx
        }
        guard let first = pixels(a), let second = pixels(b),
              let p = first.data?.assumingMemoryBound(to: UInt32.self),
              let q = second.data?.assumingMemoryBound(to: UInt32.self) else { return nil }
        return withExtendedLifetime((first, second)) {
            var left = w, top = h, right = -1, bottom = -1
            for y in 0..<h {
                let offset = w*y
                if memcmp(p + offset, q + offset, 4*w) == 0 { continue }
                top = min(top, y)
                bottom = y
                for x in 0..<w where p[offset+x] != q[offset+x] {
                    left = min(left, x)
                    right = max(right, x)
                }
            }
            if right < 0 { return CGRect.zero }
            return CGRect(x: left, y: top, width: right-left+1, height: bottom-top+1)
        }
    }
}
#endif
