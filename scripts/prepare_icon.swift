// Turns the generated artwork (assets/AppIcon-source.png) into a clean 1024px
// macOS icon: finds the tile, crops it, places it on Apple's icon grid
// (824px tile, 100px margins) and clips to a continuous rounded rect so no
// stray pixels survive outside the shape.
import AppKit
let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[1]),
      let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("usage: prepare_icon in.png out.png"); exit(1) }
let w = cg.width, h = cg.height
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
// A row/column belongs to the tile if many of its pixels are opaque.
func opaqueCount(row y: Int) -> Int { (0..<w).reduce(0) { $0 + (px[(y * w + $1) * 4 + 3] > 200 ? 1 : 0) } }
func opaqueCount(col x: Int) -> Int { (0..<h).reduce(0) { $0 + (px[($1 * w + x) * 4 + 3] > 200 ? 1 : 0) } }
let rows = (0..<h).filter { opaqueCount(row: $0) > w / 5 }
let cols = (0..<w).filter { opaqueCount(col: $0) > h / 5 }
guard let r0 = rows.first, let r1 = rows.last, let c0 = cols.first, let c1 = cols.last else { exit(1) }
// CGContext rows are bottom-up; convert to a top-left crop rect for CGImage.cropping.
let crop = CGRect(x: c0, y: h - 1 - r1, width: c1 - c0 + 1, height: r1 - r0 + 1)
guard let tile = cg.cropping(to: crop) else { exit(1) }
let size = 1024, inset: CGFloat = 100, side = CGFloat(size) - inset * 2
let out = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
out.interpolationQuality = .high
let rect = CGRect(x: inset, y: inset, width: side, height: side)
let path = NSBezierPath(roundedRect: rect, xRadius: side * 0.225, yRadius: side * 0.225).cgPath
out.addPath(path); out.clip()
out.draw(tile, in: rect)
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("tile \(Int(crop.width))x\(Int(crop.height)) → \(args[2])")
