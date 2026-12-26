// Decode only the synthetic QA image from stdin. Never save a screenshot.
import CoreGraphics
import Foundation
import ImageIO

let data = FileHandle.standardInput.readDataToEndOfFile()
let source = CGImageSourceCreateWithData(data as CFData, nil)!
let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let args = CommandLine.arguments.dropFirst().map { Double($0)! }
let (scale, x, y) = (args[0], args[1], args[2])
precondition(image.width == Int(ceil(args[3] * scale)) && image.height == Int(ceil(args[4] * scale)))
let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
func pixel(_ x: Double, _ y: Double) -> (UInt8, UInt8, UInt8) {
    let i = (Int(y * scale) * image.width + Int(x * scale)) * 4
    return (pixels[i], pixels[i+1], pixels[i+2])
}
precondition(pixel(5, 5) == (0, 0, 0))
let blue = pixel(x+20, y+22)
precondition(blue.2 > 145 && blue.0 < 80 && blue.1 > 55)
for offset in [108, 162, 216] {
    for row in 0..<44 {
        for column in 0..<Int(args[5]) {
            precondition(pixel(x+Double(column), y+Double(offset+row)) == (0, 0, 0))
        }
    }
}
print("PASS PNG", image.width, image.height, data.count, "bytes, button and 3 masked regions")
