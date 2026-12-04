import AppKit

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 5, let path = arguments.first,
      let bitmap = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: path))) else {
    fatalError("Expected a screenshot and four normalized bounds")
}
let bounds = arguments.dropFirst().compactMap(Double.init)
guard bounds.count == 4, bounds.allSatisfy({ (0...1).contains($0) }),
      bounds[0] < bounds[2], bounds[1] < bounds[3] else {
    fatalError("Expected a normalized screenshot region")
}
let left = Int((bounds[0] * Double(bitmap.pixelsWide)).rounded())
let top = Int((bounds[1] * Double(bitmap.pixelsHigh)).rounded())
let right = Int((bounds[2] * Double(bitmap.pixelsWide)).rounded())
let bottom = Int((bounds[3] * Double(bitmap.pixelsHigh)).rounded())
var rgb = Data(capacity: (right - left) * (bottom - top) * 3)
for y in top..<bottom {
    for x in left..<right {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
            fatalError("Cannot read the simulator screenshot pixel")
        }
        for channel in [color.redComponent, color.greenComponent, color.blueComponent] {
            rgb.append(UInt8(clamping: Int((channel * 255).rounded())))
        }
    }
}
let metadata = [bitmap.pixelsWide, bitmap.pixelsHigh, left, top, right - left, bottom - top]
FileHandle.standardOutput.write(try JSONEncoder().encode(metadata) + Data([10]) + rgb)
