import simd

/// User-adjustable values, all in external-display pixels.
struct CorrectionSettings: Codable, Equatable {
    var redX: Float = 0
    var redY: Float = 0
    var blueX: Float = 0
    var blueY: Float = 0
    var redRadial: Float = 0
    var blueRadial: Float = 0
}

enum ResampleFilter: UInt32, CaseIterable, Identifiable {
    case nearest = 0
    case bilinear = 1
    case catmullRom = 2

    var id: UInt32 { rawValue }

    var title: String {
        switch self {
        case .nearest: "Whole pixel"
        case .bilinear: "Bilinear"
        case .catmullRom: "Sharp"
        }
    }
}

enum CompareMode: UInt32, CaseIterable, Identifiable {
    case corrected = 0
    case original = 1
    case split = 2

    var id: UInt32 { rawValue }

    var title: String {
        switch self {
        case .corrected: "Corrected"
        case .original: "Original"
        case .split: "Split"
        }
    }
}

/// Must match `ChromaUniforms` in ChromaShader.metal (32 bytes).
struct ChromaUniforms {
    var redOffset: SIMD2<Float>
    var blueOffset: SIMD2<Float>
    var redRadial: Float
    var blueRadial: Float
    var filterMode: UInt32
    var compareMode: UInt32
}
