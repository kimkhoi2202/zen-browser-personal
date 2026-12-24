// Makes the app icon from Zen's own logo (design/zen-branding/logo1024.png, copied from
// configs/branding/release/logo1024.png at the root of this repository).
//
// Zen's artwork is a rounded square with clear corners. iOS rounds icons itself and refuses
// transparency, so the artwork is laid over a full square of the same near-black.
//
// Usage: swift scripts/make-app-icon.swift <logo.png> <AppIcon.png>
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-app-icon.swift <logo.png> <AppIcon.png>\n".utf8))
    exit(64)
}

guard let logo = NSImage(contentsOfFile: arguments[0])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write(Data("cannot read \(arguments[0])\n".utf8))
    exit(66)
}

let side = 1024
guard let context = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else { fatalError("no drawing context") }

let square = CGRect(x: 0, y: 0, width: side, height: side)
// #202020, the colour of the square in Zen's logo.
context.setFillColor(CGColor(srgbRed: 0x20 / 255.0, green: 0x20 / 255.0, blue: 0x20 / 255.0, alpha: 1))
context.fill(square)
context.interpolationQuality = .high
context.draw(logo, in: square)

guard let image = context.makeImage(),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else { fatalError("cannot encode the icon") }
try data.write(to: URL(fileURLWithPath: arguments[1]))
print("wrote \(arguments[1])")
