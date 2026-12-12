// Compare two screenshot baselines of docs/uikit-baseline.md, state by state.
// Run it through Scripts/uikit-baseline/compare, which builds this file once.
// It uses only ImageIO and CoreGraphics.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let help = """
Usage: Scripts/uikit-baseline/compare <baseline-dir> <candidate-dir> [options]

Compares every PNG of <baseline-dir> with the PNG at the same relative path
in <candidate-dir> (<device>/<lang>-<appearance>[-<size>]/<state>.png, as
Scripts/uikit-baseline/capture writes them).

A pixel differs when any of its R, G, B or A channels differs by more than the
channel threshold. A state fails when more than the allowed fraction of its
unmasked pixels differ, when the image sizes differ, or when the candidate has
no image for it. Masked pixels are the union of the mask rectangles in both
sidecar JSON files (the map canvas, the keyboard, the focused field); a missing
or unreadable sidecar contributes no masks and is named in the note. When a
sidecar lists alternates (a state shot twice without settling), a match of any
baseline shot with any candidate shot passes.

Options:
  --delta <n>          per-channel threshold, 0-255 (default 8, i.e. 8/255)
  --max-fraction <f>   allowed fraction of differing unmasked pixels
                       (default 0.001, i.e. 0.1 %)
  --states <list>      comma-separated state ids or id prefixes (default: all)
  --out <dir>          where the difference images and index.html go
                       (default: <candidate-dir>/_compare-<baseline name>)
  -h, --help           this text

For each state it writes <out>/<same relative path>.diff.png: the candidate in
grey, differing pixels in red, masked pixels tinted blue. <out>/index.html
lists every state with its numbers and the three images.

Exit status: 0 when every state passes, 1 when any fails, 2 on a usage error.
"""

struct Options {
    var baseline: URL
    var candidate: URL
    var delta = 8
    var maxFraction = 0.001
    var states: [String] = []
    var out: URL?
}

func parseOptions() -> Options {
    var arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.contains("-h") || arguments.contains("--help") {
        print(help)
        exit(0)
    }
    var positional: [String] = []
    var delta = 8, maxFraction = 0.001, states: [String] = [], out: URL?
    func value(_ name: String) -> String {
        guard !arguments.isEmpty else { usage("\(name) needs a value") }
        return arguments.removeFirst()
    }
    while !arguments.isEmpty {
        let argument = arguments.removeFirst()
        switch argument {
        case "--delta":
            guard let number = Int(value(argument)), (0 ... 255).contains(number) else { usage("--delta is 0-255") }
            delta = number
        case "--max-fraction":
            guard let number = Double(value(argument)), (0 ... 1).contains(number) else { usage("--max-fraction is 0-1") }
            maxFraction = number
        case "--states":
            states = value(argument).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        case "--out":
            out = URL(fileURLWithPath: value(argument))
        default:
            if argument.hasPrefix("-") { usage("unknown option \(argument)") }
            positional.append(argument)
        }
    }
    guard positional.count == 2 else { usage("give a baseline folder and a candidate folder") }
    return Options(
        baseline: URL(fileURLWithPath: positional[0]).standardizedFileURL,
        candidate: URL(fileURLWithPath: positional[1]).standardizedFileURL,
        delta: delta, maxFraction: maxFraction, states: states, out: out
    )
}

func usage(_ message: String) -> Never {
    FileHandle.standardError.write(Data("compare: \(message)\n\n\(help)\n".utf8))
    exit(2)
}

// MARK: - Images

struct Bitmap {
    let width: Int
    let height: Int
    var pixels: [UInt8]  // RGBA, premultiplied, sRGB, top row first
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func loadBitmap(_ url: URL) -> Bitmap? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let width = image.width, height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
        guard let context = CGContext(
            data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return drawn ? Bitmap(width: width, height: height, pixels: pixels) : nil
}

func writePNG(_ bitmap: Bitmap, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var pixels = bitmap.pixels
    let image = pixels.withUnsafeMutableBytes { raw -> CGImage? in
        CGContext(
            data: raw.baseAddress, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8,
            bytesPerRow: bitmap.width * 4, space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage()
    }
    guard let image,
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

// MARK: - Sidecars and masks

struct Sidecar {
    var masks: [(x: Int, y: Int, width: Int, height: Int)] = []
    var alternates: [String] = []
    var settled = true
    /// Why no masks were read: the JSON file is missing or is not a sidecar.
    var problem: String?
}

func loadSidecar(_ png: URL) -> Sidecar {
    let url = png.deletingPathExtension().appendingPathExtension("json")
    guard let data = try? Data(contentsOf: url) else { return Sidecar(problem: "no sidecar") }
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return Sidecar(problem: "unreadable sidecar")
    }
    var sidecar = Sidecar()
    for mask in json["masks"] as? [[String: Any]] ?? [] {
        if let x = mask["x"] as? Int, let y = mask["y"] as? Int,
           let width = mask["width"] as? Int, let height = mask["height"] as? Int {
            sidecar.masks.append((x, y, width, height))
        }
    }
    sidecar.alternates = json["alternates"] as? [String] ?? []
    sidecar.settled = json["settled"] as? Bool ?? true
    return sidecar
}

/// 1 where a pixel is masked.
func maskBitmap(width: Int, height: Int, rects: [(x: Int, y: Int, width: Int, height: Int)]) -> [UInt8] {
    var mask = [UInt8](repeating: 0, count: width * height)
    for rect in rects {
        let minX = max(0, rect.x), maxX = min(width, rect.x + rect.width)
        let minY = max(0, rect.y), maxY = min(height, rect.y + rect.height)
        guard minX < maxX, minY < maxY else { continue }
        for row in minY ..< maxY {
            for column in minX ..< maxX { mask[row * width + column] = 1 }
        }
    }
    return mask
}

// MARK: - Comparison

struct Difference {
    var differing = 0
    var unmasked = 0
    var fraction: Double { unmasked == 0 ? 0 : Double(differing) / Double(unmasked) }
    var image: Bitmap
}

func difference(_ a: Bitmap, _ b: Bitmap, mask: [UInt8], delta: Int) -> Difference {
    var out = Bitmap(width: b.width, height: b.height, pixels: [UInt8](repeating: 255, count: b.pixels.count))
    var differing = 0, unmasked = 0
    a.pixels.withUnsafeBufferPointer { pa in
        b.pixels.withUnsafeBufferPointer { pb in
            out.pixels.withUnsafeMutableBufferPointer { po in
                for index in 0 ..< mask.count {
                    let offset = index * 4
                    // The candidate in light grey, so red differences stand out.
                    let grey = (Int(pb[offset]) * 30 + Int(pb[offset + 1]) * 59 + Int(pb[offset + 2]) * 11) / 100
                    let light = UInt8(160 + grey * 95 / 255)
                    if mask[index] == 1 {
                        po[offset] = light / 2
                        po[offset + 1] = light / 2
                        po[offset + 2] = 255
                        continue
                    }
                    unmasked += 1
                    var differs = false
                    for channel in 0 ..< 4 where abs(Int(pa[offset + channel]) - Int(pb[offset + channel])) > delta {
                        differs = true
                        break
                    }
                    if differs {
                        differing += 1
                        po[offset] = 255
                        po[offset + 1] = 0
                        po[offset + 2] = 0
                    } else {
                        po[offset] = light
                        po[offset + 1] = light
                        po[offset + 2] = light
                    }
                }
            }
        }
    }
    return Difference(differing: differing, unmasked: unmasked, image: out)
}

struct Row {
    let path: String  // relative, without .png
    let status: String  // pass, FAIL, missing, size, unreadable, extra
    let differing: Int
    let unmasked: Int
    let fraction: Double
    let note: String
    // The images this run compared (the winning pair when there are
    // alternates) and the overlay it wrote; nil when there is none.
    var baselineImage: URL? = nil
    var candidateImage: URL? = nil
    var overlay: URL? = nil
    var failed: Bool { status != "pass" && status != "extra" }
}

func pngs(in root: URL, skipping skipped: URL?) -> [String] {
    guard let enumerator = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
    ) else { return [] }
    var result: [String] = []
    let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
    for case let url as URL in enumerator {
        let path = url.standardizedFileURL.path
        // The report folder and what is inside it, matched by whole path
        // components: "baseline" does not skip a sibling "baseline-before".
        let inSkipped = skipped.map { path == $0.path || path.hasPrefix($0.path + "/") } ?? false
        if url.lastPathComponent.hasPrefix("_") || inSkipped {
            enumerator.skipDescendants()
            continue
        }
        let name = url.lastPathComponent
        guard name.hasSuffix(".png"), !name.contains(".failed."), !name.contains(".alt"), !name.hasSuffix(".diff.png")
        else { continue }
        result.append(String(path.dropFirst(rootPath.count).dropLast(4)))
    }
    return result.sorted()
}

func selected(_ path: String, _ filter: [String]) -> Bool {
    guard !filter.isEmpty else { return true }
    let state = (path as NSString).lastPathComponent
    return filter.contains { state == $0 || state.hasPrefix($0) }
}

// MARK: - Main

let options = parseOptions()
for (name, folder) in [("baseline", options.baseline), ("candidate", options.candidate)] {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
          FileManager.default.isReadableFile(atPath: folder.path)
    else {
        FileHandle.standardError.write(Data("compare: the \(name) folder \(folder.path) is missing or unreadable\n".utf8))
        exit(2)
    }
}
let out = options.out ?? options.candidate.appendingPathComponent("_compare-\(options.baseline.lastPathComponent)")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let baselinePaths = pngs(in: options.baseline, skipping: out).filter { selected($0, options.states) }
let candidatePaths = Set(pngs(in: options.candidate, skipping: out).filter { selected($0, options.states) })
// A comparison without baseline shots tests no pixels; it fails rather than
// passing with every candidate shot listed as extra.
guard !baselinePaths.isEmpty else {
    let filter = options.states.isEmpty ? "" : " matching \(options.states.joined(separator: ","))"
    FileHandle.standardError.write(Data("compare: no baseline shots\(filter) in \(options.baseline.path)\n".utf8))
    exit(1)
}
var rows: [Row] = []

for path in baselinePaths {
    let baseURL = options.baseline.appendingPathComponent(path + ".png")
    let candidateURL = options.candidate.appendingPathComponent(path + ".png")
    guard candidatePaths.contains(path) else {
        rows.append(Row(
            path: path, status: "missing", differing: 0, unmasked: 0, fraction: 1, note: "no candidate image",
            baselineImage: baseURL
        ))
        continue
    }
    let baseSidecar = loadSidecar(baseURL), candidateSidecar = loadSidecar(candidateURL)
    let folderA = baseURL.deletingLastPathComponent(), folderB = candidateURL.deletingLastPathComponent()
    let shotsA = [baseURL] + baseSidecar.alternates.map { folderA.appendingPathComponent($0) }
    let shotsB = [candidateURL] + candidateSidecar.alternates.map { folderB.appendingPathComponent($0) }
    var best: Difference?
    var bestPair: (URL, URL)?
    var note = ""
    var sizeMismatch = false
    var unreadable = false
    for a in shotsA {
        guard let bitmapA = loadBitmap(a) else { unreadable = true; continue }
        for b in shotsB {
            guard let bitmapB = loadBitmap(b) else { unreadable = true; continue }
            guard bitmapA.width == bitmapB.width, bitmapA.height == bitmapB.height else {
                sizeMismatch = true
                note = "baseline \(bitmapA.width)x\(bitmapA.height), candidate \(bitmapB.width)x\(bitmapB.height)"
                continue
            }
            let mask = maskBitmap(
                width: bitmapA.width, height: bitmapA.height,
                rects: baseSidecar.masks + candidateSidecar.masks
            )
            let result = difference(bitmapA, bitmapB, mask: mask, delta: options.delta)
            if best == nil || result.fraction < best!.fraction {
                best = result
                bestPair = (a, b)
            }
        }
    }
    guard let best else {
        rows.append(Row(
            path: path, status: sizeMismatch ? "size" : "unreadable", differing: 0, unmasked: 0, fraction: 1,
            note: sizeMismatch ? note : "could not read an image",
            baselineImage: baseURL, candidateImage: candidateURL
        ))
        continue
    }
    if unreadable { note = "an alternate could not be read" }
    // Without its sidecar a shot is compared without its masks.
    for (name, sidecar) in [("baseline", baseSidecar), ("candidate", candidateSidecar)] {
        if let problem = sidecar.problem { note += (note.isEmpty ? "" : "; ") + "\(name): \(problem), its masks are not applied" }
    }
    if !baseSidecar.settled && baseSidecar.alternates.isEmpty { note += (note.isEmpty ? "" : "; ") + "baseline did not settle" }
    if !candidateSidecar.settled && candidateSidecar.alternates.isEmpty { note += (note.isEmpty ? "" : "; ") + "candidate did not settle" }
    let overlay = out.appendingPathComponent(path + ".diff.png")
    try writePNG(best.image, to: overlay)
    rows.append(Row(
        path: path, status: best.fraction <= options.maxFraction ? "pass" : "FAIL",
        differing: best.differing, unmasked: best.unmasked, fraction: best.fraction, note: note,
        baselineImage: bestPair?.0, candidateImage: bestPair?.1, overlay: overlay
    ))
}
for path in candidatePaths.subtracting(baselinePaths).sorted() {
    rows.append(Row(
        path: path, status: "extra", differing: 0, unmasked: 0, fraction: 0, note: "not in the baseline",
        candidateImage: options.candidate.appendingPathComponent(path + ".png")
    ))
}

// MARK: - Report

func percent(_ value: Double) -> String { String(format: "%.4f%%", value * 100) }

let width = max(40, rows.map(\.path.count).max() ?? 0)
print("Thresholds: per-channel delta \(options.delta)/255, at most \(percent(options.maxFraction)) of unmasked pixels")
print("\("state".padding(toLength: width, withPad: " ", startingAt: 0))  status    differing   fraction  note")
for row in rows {
    print(
        row.path.padding(toLength: width, withPad: " ", startingAt: 0)
            + "  " + row.status.padding(toLength: 8, withPad: " ", startingAt: 0)
            + String(format: "%11d", row.differing)
            + "  " + percent(row.fraction).padding(toLength: 9, withPad: " ", startingAt: 0)
            + "  " + row.note
    )
}
let failures = rows.filter(\.failed)
let passes = rows.filter { $0.status == "pass" }.count
print("\(rows.count) states: \(passes) passed, \(failures.count) failed, \(rows.filter { $0.status == "extra" }.count) only in the candidate")

func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

var html = """
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Baseline comparison</title>
<style>
body { font: 14px -apple-system, system-ui, sans-serif; margin: 24px; color: #1d1d1f; }
table { border-collapse: collapse; }
td, th { padding: 6px 10px; border-bottom: 1px solid #ddd; text-align: left; vertical-align: top; }
td.number { text-align: right; font-variant-numeric: tabular-nums; }
.fail td:first-child { border-left: 4px solid #d70015; }
.status-FAIL, .status-missing, .status-size, .status-unreadable { color: #d70015; font-weight: 600; }
img { width: 180px; border: 1px solid #ccc; }
</style></head><body>
<h1>Baseline comparison</h1>
<p>Baseline <code>\(escape(options.baseline.path))</code><br>Candidate <code>\(escape(options.candidate.path))</code></p>
<p>A pixel differs when a channel differs by more than \(options.delta)/255. A state fails when more than
\(percent(options.maxFraction)) of its unmasked pixels differ. Red: differing pixels. Blue: masked.</p>
<p>\(rows.count) states: \(passes) passed, \(failures.count) failed.</p>
<table><tr><th>State</th><th>Status</th><th>Differing</th><th>Fraction</th><th>Baseline</th><th>Candidate</th><th>Difference</th><th>Note</th></tr>

"""
for row in rows.sorted(by: { ($0.failed ? 0 : 1, $0.path) < ($1.failed ? 0 : 1, $1.path) }) {
    func image(_ url: URL?) -> String {
        guard let url else { return "" }
        return FileManager.default.fileExists(atPath: url.path)
            ? "<a href=\"\(escape(url.absoluteString))\"><img loading=\"lazy\" src=\"\(escape(url.absoluteString))\"></a>"
            : ""
    }
    html += "<tr class=\"\(row.failed ? "fail" : "")\"><td>\(escape(row.path))</td>"
        + "<td class=\"status-\(row.status)\">\(row.status)</td>"
        + "<td class=\"number\">\(row.differing)</td><td class=\"number\">\(percent(row.fraction))</td>"
        + "<td>\(image(row.baselineImage))</td>"
        + "<td>\(image(row.candidateImage))</td>"
        + "<td>\(image(row.overlay))</td>"
        + "<td>\(escape(row.note))</td></tr>\n"
}
html += "</table></body></html>\n"
try Data(html.utf8).write(to: out.appendingPathComponent("index.html"))
print("Report: \(out.appendingPathComponent("index.html").path)")
exit(failures.isEmpty ? 0 : 1)
