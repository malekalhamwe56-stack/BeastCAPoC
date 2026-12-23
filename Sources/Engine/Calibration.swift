import Foundation

/// Nine-point calibration. The user moves a red (then blue) cross until it sits on the green one;
/// the measured offsets are fitted to the shader's model: shift = offset + q * radial,
/// q = (pixel - centre) / (width / 2). Foundation only, so it is tested on the CI Mac.
struct Calibration: Equatable {
    static let fractions = [0.12, 0.5, 0.88]

    var active = false
    var point = 0
    var editingBlue = false
    var step: Float = 0.5
    var red = [SIMD2<Float>](repeating: .zero, count: 9)
    var blue = [SIMD2<Float>](repeating: .zero, count: 9)

    /// Pixel position of point `index` in a picture of the given size.
    static func position(_ index: Int, width: Float, height: Float) -> SIMD2<Float> {
        SIMD2(width * Float(fractions[index % 3]), height * Float(fractions[index / 3]))
    }

    static func q(_ index: Int, width: Float, height: Float) -> SIMD2<Float> {
        (position(index, width: width, height: height) - SIMD2(width, height) * 0.5) / (width * 0.5)
    }

    /// Start from the current settings so that a second pass only refines them.
    mutating func seed(redOffset: SIMD2<Float>, redRadial: Float,
                       blueOffset: SIMD2<Float>, blueRadial: Float, width: Float, height: Float) {
        for i in 0..<9 {
            let q = Self.q(i, width: width, height: height)
            red[i] = redOffset + q * redRadial
            blue[i] = blueOffset + q * blueRadial
        }
    }

    mutating func nudge(x: Float, y: Float) {
        let move = SIMD2(x, y) * step
        if editingBlue { blue[point] += move } else { red[point] += move }
    }

    /// Least squares for offset and radial of one channel.
    static func fit(_ measured: [SIMD2<Float>], width: Float, height: Float)
        -> (offset: SIMD2<Float>, radial: Float) {
        let qs = (0..<9).map { q($0, width: width, height: height) }
        let meanQ = qs.reduce(SIMD2<Float>.zero, +) / 9
        let meanD = measured.reduce(SIMD2<Float>.zero, +) / 9
        var top: Float = 0
        var bottom: Float = 0
        for i in 0..<9 {
            let a = qs[i] - meanQ
            let b = measured[i] - meanD
            top += a.x * b.x + a.y * b.y
            bottom += a.x * a.x + a.y * a.y
        }
        let radial = top / bottom
        return (meanD - meanQ * radial, radial)
    }
}
