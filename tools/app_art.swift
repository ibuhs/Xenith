// app_art.swift <icon, or a system symbol and a colour such as cloud.fill:107C10> <cover.jpg> <backdrop.jpg> <where the mark stands, 0 to 1>
// The backdrop is the icon's ground, its left edge stretched over a wide picture, with the mark faintly on
// it: the library writes in white over it. Each icon is a white mark on a coloured ground.
import AppKit

let arguments = CommandLine.arguments

func drawn(_ symbol: String, on ground: Int) -> CGImage {
    let side = 1024, canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    canvas.setFillColor(red: CGFloat(ground >> 16 & 255) / 255, green: CGFloat(ground >> 8 & 255) / 255,
                        blue: CGFloat(ground & 255) / 255, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let look = NSImage.SymbolConfiguration(pointSize: 400, weight: .regular).applying(.init(paletteColors: [.white]))
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!.withSymbolConfiguration(look)!
    let scale = 560 / max(image.size.width, image.size.height)
    let width = image.size.width * scale, height = image.size.height * scale
    NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
    image.draw(in: CGRect(x: (1024 - width) / 2, y: (1024 - height) / 2, width: width, height: height))
    return canvas.makeImage()!
}

let drawing = arguments[1].split(separator: ":")
let icon = drawing.count == 2 ? drawn(String(drawing[0]), on: Int(drawing[1], radix: 16)!)
    : NSImage(contentsOfFile: arguments[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!

func write(_ path: String, _ width: Int, _ height: Int, _ draw: (CGContext) -> Void) {
    let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    canvas.interpolationQuality = .high
    draw(canvas)
    let bitmap = NSBitmapImageRep(cgImage: canvas.makeImage()!)
    try! bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: path))
}

let side = 1080
let colours = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
colours.interpolationQuality = .high
colours.draw(icon, in: CGRect(x: 0, y: 0, width: side, height: side))
let pixels = colours.data!.assumingMemoryBound(to: UInt8.self)
// The mark is what is lighter than the ground (the colour at the left edge), whatever colour the ground is.
let ground = (0..<3).map { Int(pixels[(side / 2 * side + 2) * 4 + $0]) }
let red = (0..<side * side).map { at -> UInt8 in
    let lighter = (0..<3).map { c in Double(Int(pixels[at * 4 + c]) - ground[c]) / Double(max(1, 255 - ground[c])) }.max()!
    return UInt8(max(0, min(255, (lighter - 0.16) / 0.75 * 255)))
}
let mark = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                   provider: CGDataProvider(data: Data(red) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!

write(arguments[2], 800, 800) { $0.draw(icon, in: CGRect(x: 0, y: 0, width: 800, height: 800)) }
write(arguments[3], 1920, 1080) { canvas in
    let edge = icon.cropping(to: CGRect(x: 2, y: 0, width: 2, height: icon.height))!
    canvas.draw(edge, in: CGRect(x: -960, y: 0, width: 3840, height: 1080))
    canvas.clip(to: CGRect(x: 1920 * Double(arguments[4])! - 540, y: 0, width: 1080, height: 1080), mask: mark)
    canvas.setFillColor(CGColor(gray: 1, alpha: 0.16))
    canvas.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
}
