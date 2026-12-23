// swiftc Sources/Engine/Calibration.swift Verification/calibration_tests.swift
@main
struct CalibrationTests {
    static func main() {
        var c = Calibration()
        c.seed(redOffset: SIMD2(1.25, -0.75), redRadial: 2,
               blueOffset: SIMD2(-0.5, 0.25), blueRadial: -1.5, width: 1920, height: 1200)
        let red = Calibration.fit(c.red, width: 1920, height: 1200)
        let blue = Calibration.fit(c.blue, width: 1920, height: 1200)
        precondition(abs(red.offset.x - 1.25) < 1e-4 && abs(red.offset.y + 0.75) < 1e-4)
        precondition(abs(red.radial - 2) < 1e-4)
        precondition(abs(blue.offset.x + 0.5) < 1e-4 && abs(blue.radial + 1.5) < 1e-4)
        c.nudge(x: 1, y: 0)
        precondition(abs(c.red[0].x - (1.25 + 2 * Calibration.q(0, width: 1920, height: 1200).x + 0.5)) < 1e-4)
        print("calibration tests passed")
    }
}
