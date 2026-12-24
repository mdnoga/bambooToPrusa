import AppKit
// Draws the app icon: swift scripts/icon.swift out.png
let size = 1024.0, img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(red: 0.99, green: 0.47, blue: 0.16, alpha: 1), ending: NSColor(red: 0.86, green: 0.30, blue: 0.05, alpha: 1))!.draw(in: body, angle: -90)
let conf = NSImage.SymbolConfiguration(pointSize: 460, weight: .medium).applying(.init(paletteColors: [.white]))
let s = NSImage(systemSymbolName: "cube.fill", accessibilityDescription: nil)!.withSymbolConfiguration(conf)!
s.draw(in: NSRect(x: (size - s.size.width) / 2, y: (size - s.size.height) / 2, width: s.size.width, height: s.size.height))
img.unlockFocus()
try NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
