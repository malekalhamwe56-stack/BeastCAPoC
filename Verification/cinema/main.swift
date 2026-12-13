// Runs the app's CinemaEngine and CinemaShaders.metal on a real Metal GPU (a Mac or a CI runner)
// with synthetic moving pictures. Checks the engine only, not the iPhone or the glasses.
import Foundation
import Metal

guard let device = MTLCreateSystemDefaultDevice() else {
    print("SKIP: no Metal device on this machine")
    exit(0)
}
print("GPU: \(device.name)")
let source = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let library = try device.makeLibrary(source: source, options: nil)
guard let engine = CinemaEngine(device: device, library: library), let queue = device.makeCommandQueue() else {
    print("FAIL: pipelines could not be created")
    exit(1)
}

var failures = 0
func check(_ name: String, _ passed: Bool) {
    print("\(passed ? "PASS" : "FAIL"): \(name)")
    if !passed { failures += 1 }
}

func makeTexture(_ width: Int, _ height: Int, _ bytes: [UInt8]? = nil) -> any MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .shared
    let t = device.makeTexture(descriptor: d)!
    if let bytes {
        t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
    }
    return t
}

func read(_ t: any MTLTexture) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: t.width * t.height * 4)
    t.getBytes(&out, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
    return out
}

/// Ingests the frames in order, renders at `t`, returns the pixels.
func run(_ frames: [[UInt8]], _ w: Int, _ h: Int, t: Float, rotation: Int32 = 0) -> [UInt8] {
    engine.reset()
    var settings = PictureSettings()
    settings.sharpness = 0
    let turned = rotation == 1 || rotation == 3
    let target = makeTexture(turned ? h : w, turned ? w : h)
    for (index, bytes) in frames.enumerated() {
        let buffer = queue.makeCommandBuffer()!
        engine.ingest(makeTexture(w, h, bytes), rotation: rotation, smooth: true, into: buffer)
        if index == frames.count - 1 {
            engine.render(t: t, settings: settings, into: target, buffer: buffer)
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { print("GPU error: \(error)") }
    }
    return read(target)
}

let width = 960, height = 540

func hash(_ x: Int, _ y: Int, _ seed: Int) -> Double {
    var v = UInt64(bitPattern: Int64(x &* 374761393 &+ y &* 668265263 &+ seed &* 982451653))
    v = (v ^ (v >> 13)) &* 1274126177
    return Double((v ^ (v >> 16)) & 255)
}

func noise(_ x: Double, _ y: Double, _ scale: Double, _ seed: Int) -> Double {
    let fx = x / scale, fy = y / scale
    let ix = Int(floor(fx)), iy = Int(floor(fy))
    var tx = fx - floor(fx), ty = fy - floor(fy)
    tx = tx * tx * (3 - 2 * tx)
    ty = ty * ty * (3 - 2 * ty)
    let top = hash(ix, iy, seed) * (1 - tx) + hash(ix + 1, iy, seed) * tx
    let bottom = hash(ix, iy + 1, seed) * (1 - tx) + hash(ix + 1, iy + 1, seed) * tx
    return top * (1 - ty) + bottom * ty
}

/// Panning background, a moving block and a still "subtitle" overlay.
func scene(_ t: Double, pan: (Double, Double), move: (Double, Double)) -> [UInt8] {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let ox = Double(x) - (200 + move.0 * t), oy = Double(y) - (180 + move.1 * t)
            let inObject = ox >= 0 && ox < 200 && oy >= 0 && oy < 140
            // Irregular strokes, like subtitle text. Evenly repeating stripes are a known weak
            // case for block matching and are not covered here.
            let inBar = y >= 480 && y < 500 && x >= 320 && x < 640 && hash(x / 4, 0, 99) > 127
            for c in 0..<3 {
                var v: Double
                if inBar {
                    v = 255
                } else if inObject {
                    v = noise(ox, oy, 22, 20 + c)
                } else {
                    let bx = Double(x) + pan.0 * t, by = Double(y) + pan.1 * t
                    v = 0.65 * noise(bx, by, 48, c) + 0.35 * noise(bx, by, 14, 10 + c)
                }
                bytes[(y * width + x) * 4 + c] = UInt8(max(0, min(255, v.rounded())))
            }
        }
    }
    return bytes
}

func psnr(_ a: [UInt8], _ b: [UInt8]) -> Double {
    var sum = 0.0, count = 0.0
    for y in 40..<(height - 40) {
        for x in 60..<(width - 60) {
            for c in 0..<3 {
                let d = Double(a[(y * width + x) * 4 + c]) - Double(b[(y * width + x) * 4 + c])
                sum += d * d
                count += 1
            }
        }
    }
    return sum == 0 ? 99 : 10 * log10(255 * 255 / (sum / count))
}

let cases: [(String, (Double, Double), (Double, Double))] = [
    ("slow pan", (9, 3), (22, -8)),
    ("fast pan", (36, 0), (-30, 18)),
    ("object only", (0, 0), (33, 9)),
]
for (name, pan, move) in cases {
    let a = scene(0, pan: pan, move: move), b = scene(1, pan: pan, move: move)
    let truth = scene(0.5, pan: pan, move: move)
    let mid = run([a, b], width, height, t: 0.5)
    let blend = zip(a, b).map { UInt8((Int($0) + Int($1)) / 2) }
    let ours = psnr(mid, truth), plain = psnr(blend, truth)
    check("\(name): interpolated \(String(format: "%.1f", ours)) dB, plain blend \(String(format: "%.1f", plain)) dB",
          ours > plain + 4)
}

let a = scene(0, pan: (9, 3), move: (22, -8)), b = scene(1, pan: (9, 3), move: (22, -8))
let last = run([a, b], width, height, t: 1)
let worst = zip(last, b).map { abs(Int($0) - Int($1)) }.max() ?? 255
check("t = 1 with neutral settings returns the newest frame (max error \(worst))", worst <= 1)

// A red block in the top-left corner must land top-right after a quarter turn clockwise.
var marked = [UInt8](repeating: 0, count: 64 * 32 * 4)
for y in 0..<8 { for x in 0..<8 { marked[(y * 64 + x) * 4 + 2] = 255 } }
let turned = run([marked], 64, 32, t: 1, rotation: 1)
check("portrait rotation", turned[(2 * 32 + 29) * 4 + 2] > 200 && turned[(2 * 32 + 2) * 4 + 2] < 50)

exit(failures == 0 ? 0 : 1)
