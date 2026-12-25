import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else {
  fputs("Usage: swift build_demo_gif.swift <frames_dir> <output_gif> [delay_seconds]\n", stderr)
  exit(64)
}

let framesDir = URL(fileURLWithPath: args[1], isDirectory: true)
let outputUrl = URL(fileURLWithPath: args[2])
let delaySeconds = args.count >= 4 ? (Double(args[3]) ?? 0.10) : 0.10

let fileManager = FileManager.default
let frameUrls = try fileManager.contentsOfDirectory(
  at: framesDir,
  includingPropertiesForKeys: nil,
  options: [.skipsHiddenFiles]
)
.filter { $0.pathExtension.lowercased() == "png" }
.sorted { $0.lastPathComponent < $1.lastPathComponent }

guard !frameUrls.isEmpty else {
  fputs("Error: no PNG frames found in \(framesDir.path)\n", stderr)
  exit(1)
}

try fileManager.createDirectory(
  at: outputUrl.deletingLastPathComponent(),
  withIntermediateDirectories: true
)

guard let destination = CGImageDestinationCreateWithURL(
  outputUrl as CFURL,
  UTType.gif.identifier as CFString,
  frameUrls.count,
  nil
) else {
  fputs("Error: failed to create GIF destination at \(outputUrl.path)\n", stderr)
  exit(1)
}

let fileProperties: [CFString: Any] = [
  kCGImagePropertyGIFDictionary: [
    kCGImagePropertyGIFLoopCount: 0,
  ],
]
CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

let frameProperties: [CFString: Any] = [
  kCGImagePropertyGIFDictionary: [
    kCGImagePropertyGIFDelayTime: delaySeconds,
    kCGImagePropertyGIFUnclampedDelayTime: delaySeconds,
  ],
]

for url in frameUrls {
  guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
  else {
    fputs("Error: failed to decode frame \(url.path)\n", stderr)
    exit(1)
  }
  CGImageDestinationAddImage(destination, image, frameProperties as CFDictionary)
}

guard CGImageDestinationFinalize(destination) else {
  fputs("Error: failed to finalize GIF at \(outputUrl.path)\n", stderr)
  exit(1)
}
