// frames: steps through a simulator recording.
//   frames diff <mov> [x0 y0 x1 y1]                  a line of numbers for each frame: when, how much changed, how far it moved
//   frames pull <mov> <folder> <from> <to> [side]    the frames from..to as PNGs named f<index>_<seconds>.png
//   frames join <out.png> <in.png>...                pictures side by side
// The region is in fractions of the frame; motion.py sums the numbers up.
import AVFoundation
import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count > 2 else { print("usage: frames diff|pull|join ..."); exit(64) }

if args[1] == "join" {
    let pictures = args.dropFirst(3).compactMap { NSImage(contentsOfFile: $0)?.representations.first }
    let width = pictures.reduce(0) { $0 + $1.pixelsWide }, height = pictures.map(\.pixelsHigh).max() ?? 1
    let joined = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: joined)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    var x = 0
    for picture in pictures {
        picture.draw(in: NSRect(x: x, y: height - picture.pixelsHigh, width: picture.pixelsWide, height: picture.pixelsHigh))
        x += picture.pixelsWide
    }
    try joined.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

let asset = AVURLAsset(url: URL(fileURLWithPath: args[2]))
let track = asset.tracks(withMediaType: .video).first!
let reader = try AVAssetReader(asset: asset)
let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
reader.add(out); reader.startReading()
func save(_ pb: CVPixelBuffer, _ path: String, _ maxdim: Int) {
    let ci = CIImage(cvPixelBuffer: pb)
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
    let s = min(1.0, Double(maxdim) / Double(max(w, h)))
    let img = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
    let ctx = CIContext()
    let cg = ctx.createCGImage(img, from: img.extent)!
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, cg, nil); CGImageDestinationFinalize(d)
}
if args[1] == "pull" {
    let from = Int(args[4])!, to = Int(args[5])!, maxdim = args.count > 6 ? Int(args[6])! : 700
    var i = 0
    while let sb = out.copyNextSampleBuffer() {
        if i >= from && i <= to, let pb = CMSampleBufferGetImageBuffer(sb) {
            let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            save(pb, String(format: "%@/f%04d_%.3f.png", args[3], i, t), maxdim)
        }
        i += 1; if i > to { break }
    }
    exit(0)
}
// diff mode
let rx0 = args.count > 6 ? Double(args[3])! : 0.10, ry0 = args.count > 6 ? Double(args[4])! : 0.15
let rx1 = args.count > 6 ? Double(args[5])! : 0.90, ry1 = args.count > 6 ? Double(args[6])! : 0.80
let K = 12       // column bins
let step = 2     // analyse every 2nd pixel row/col
var prevSig: [Float] = []   // rows x K
var prevFull: [UInt8] = []  // coarse grid of whole frame for changed fraction
var rows = 0
var i = 0
print("idx\tt\tdt\tchgAll\tchgTop\tchgMid\tchgBot\tdy\tfit\tluma")
var prevT = 0.0
let R = 160  // search range in analysed rows (x step => px)
while let sb = out.copyNextSampleBuffer() {
    guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
    let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
    let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    let x0 = Int(rx0 * Double(w)), x1 = Int(rx1 * Double(w)), y0 = Int(ry0 * Double(h)), y1 = Int(ry1 * Double(h))
    rows = (y1 - y0) / step
    var sig = [Float](repeating: 0, count: rows * K)
    let binW = (x1 - x0) / K
    var lumaSum: Double = 0
    for r in 0..<rows {
        let y = y0 + r * step
        let row = base + y * bpr
        for k in 0..<K {
            var s = 0; var n = 0
            var x = x0 + k * binW
            let xe = x + binW
            while x < xe { let p = row + x * 4; s += Int(p[0]) + Int(p[1]) * 2 + Int(p[2]); n += 1; x += step }
            let v = Float(s) / Float(n * 4)
            sig[r * K + k] = v; lumaSum += Double(v)
        }
    }
    // coarse grid 48 x 96 for change fraction
    let GW = 48, GH = 96
    var full = [UInt8](repeating: 0, count: GW * GH)
    for gy in 0..<GH { let y = (gy * h) / GH + h / (2 * GH); let row = base + y * bpr
        for gx in 0..<GW { let x = (gx * w) / GW + w / (2 * GW); let p = row + x * 4; full[gy * GW + gx] = UInt8((Int(p[0]) + Int(p[1]) * 2 + Int(p[2])) / 4) } }
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    var chg = [0, 0, 0, 0]
    var dyBest = 0; var fit: Float = 1
    if !prevSig.isEmpty && prevSig.count == sig.count {
        for gy in 0..<GH { for gx in 0..<GW { if abs(Int(full[gy * GW + gx]) - Int(prevFull[gy * GW + gx])) > 10 { chg[0] += 1; chg[1 + min(2, gy * 3 / GH)] += 1 } } }
        func sad(_ dy: Int) -> Float { // compare sig[r] with prevSig[r - dy]
            var s: Float = 0; var n = 0
            let lo = max(0, dy), hi = min(rows, rows + dy)
            if hi - lo < rows / 3 { return .infinity }
            var r = lo
            while r < hi { let a = r * K, b = (r - dy) * K; for k in 0..<K { s += abs(sig[a + k] - prevSig[b + k]) }; n += K; r += 2 }
            return s / Float(n)
        }
        let s0 = sad(0)
        if s0 > 0.8 {
            var best = s0
            for dy in -R...R where dy != 0 { let v = sad(dy); if v < best { best = v; dyBest = dy } }
            fit = best / s0
            if fit > 0.6 { dyBest = 0 }
        }
    }
    print(String(format: "%d\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%d\t%.2f\t%.1f", i, t, t - prevT, Double(chg[0]) / Double(GW * GH), Double(chg[1]) / Double(GW * GH / 3), Double(chg[2]) / Double(GW * GH / 3), Double(chg[3]) / Double(GW * GH / 3), dyBest * step, fit, lumaSum / Double(rows * K)))
    prevSig = sig; prevFull = full; prevT = t; i += 1
}
