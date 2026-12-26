// Reconstruct a synthetic redacted image in memory and compare every pixel.
import Foundation
import ImageIO
import CoreGraphics

let data = FileHandle.standardInput.readDataToEndOfFile()
let values = try JSONSerialization.jsonObject(with: data) as! [String: Any]
func frame(_ key: String) -> CGImage {
    let bytes = Data(base64Encoded: values[key] as! String)!
    let source = CGImageSourceCreateWithData(bytes as CFData, nil)!
    return CGImageSourceCreateImageAtIndex(source, 0, nil)!
}
func pixels(_ image: CGImage) -> [UInt32] {
    let w = image.width, h = image.height
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt32.self), count: w*h))
}
let before = frame("before"), after = frame("after"), patch = frame("patch")
let rect = values["rect"] as! [String: Int]
let x = rect["x"]!, y = rect["y"]!
precondition(before.width == after.width && before.height == after.height)
precondition(rect["width"] == patch.width && rect["height"] == patch.height)
precondition(x >= 0 && y >= 0 && x+patch.width <= before.width && y+patch.height <= before.height)
var output = pixels(before)
let target = pixels(after), update = pixels(patch)
precondition(output != target)
for row in 0..<patch.height {
    let offset = before.width * (y+row) + x
    for col in 0..<patch.width { output[offset+col] = update[row*patch.width+col] }
}
precondition(output == target)
print("PASS patch", patch.width, patch.height, "exact reconstruction")
