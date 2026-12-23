import Metal
import UIKit

enum TestPattern: String, CaseIterable, Identifiable {
    case alignment = "RGB align"
    case grid = "Grid"
    case fineLines = "Fine lines"
    case textOnBlack = "White text"
    case textOnWhite = "Black text"

    var id: String { rawValue }
}

/// Draws patterns with CoreGraphics at the exact pixel size of the target,
/// so one pattern pixel is one output pixel. Drawn once, then reused every frame.
@MainActor
enum PatternRenderer {
    private static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    private static let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private static let green = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private static let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    static func texture(for pattern: TestPattern, width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        makeTexture(width: width, height: height, core: core) { context in
            let w = CGFloat(width)
            let h = CGFloat(height)
            switch pattern {
            case .alignment: drawAlignment(context, w, h)
            case .grid: drawGrid(context, w, h)
            case .fineLines: drawFineLines(context, w, h)
            case .textOnBlack: drawText(context, w, h, ink: .white, paper: black)
            case .textOnWhite: drawText(context, w, h, ink: .black, paper: white)
            }
            let ink = pattern == .textOnWhite ? UIColor.black : UIColor.white
            label("\(width) x \(height) px", at: CGPoint(x: w / 2 - 70, y: h * 0.25),
                  size: 22, color: ink, context: context)
        }
    }

    /// Green reference cross plus the red or blue cross at the offset being measured.
    static func calibrationTexture(_ c: Calibration, width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        makeTexture(width: width, height: height, core: core) { context in
            let p = Calibration.position(c.point, width: Float(width), height: Float(height))
            let offset = c.editingBlue ? c.blue[c.point] : c.red[c.point]
            func cross(_ x: Float, _ y: Float, _ color: CGColor) {
                context.setFillColor(color)
                context.fill(CGRect(x: CGFloat(x) - 40, y: CGFloat(y) - 1, width: 80, height: 2))
                context.fill(CGRect(x: CGFloat(x) - 1, y: CGFloat(y) - 40, width: 2, height: 80))
            }
            context.setBlendMode(.plusLighter)
            cross(p.x.rounded(), p.y.rounded(), green)
            cross(p.x.rounded() + offset.x, p.y.rounded() + offset.y, c.editingBlue ? blue : red)
            context.setBlendMode(.normal)
            label("\(c.point + 1)/9", at: CGPoint(x: CGFloat(width) / 2 - 20, y: CGFloat(height) * 0.3),
                  size: 22, color: .gray, context: context)
        }
    }

    /// Small white cross used by the magnified preview on the phone.
    static func loupeTexture(width: Int, height: Int, core: MetalCore) -> (any MTLTexture)? {
        makeTexture(width: width, height: height, core: core) { context in
            let cx = CGFloat(width / 2)
            let cy = CGFloat(height / 2)
            fill(context, white, cx, cy - 18, 2, 38)
            fill(context, white, cx - 18, cy, 38, 2)
            context.setStrokeColor(white)
            context.setLineWidth(1)
            context.stroke(CGRect(x: 8.5, y: 5.5, width: CGFloat(width) - 17, height: CGFloat(height) - 11))
        }
    }

    private static func makeTexture(width: Int, height: Int, core: MetalCore,
                                    draw: (CGContext) -> Void) -> (any MTLTexture)? {
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }

        // Top-left origin, so row 0 in memory is the top of the picture.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        fill(context, black, 0, 0, CGFloat(width), CGFloat(height))
        draw(context)

        guard let data = context.data else { return nil }
        return core.makeTexture(width: width, height: height, bytes: data, bytesPerRow: context.bytesPerRow)
    }

    private static func fill(_ context: CGContext, _ color: CGColor,
                             _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        context.setFillColor(color)
        context.fill(CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height))
    }

    private static func label(_ text: String, at point: CGPoint, size: CGFloat,
                              color: UIColor, context: CGContext) {
        UIGraphicsPushContext(context)
        (text as NSString).draw(at: point, withAttributes: [
            .font: UIFont.systemFont(ofSize: size),
            .foregroundColor: color
        ])
        UIGraphicsPopContext()
    }

    /// Centre, four corners and four edge midpoints.
    private static func anchors(_ w: CGFloat, _ h: CGFloat, marginX: CGFloat, marginY: CGFloat) -> [CGPoint] {
        [marginX, w / 2, w - marginX].flatMap { x in
            [marginY, h / 2, h - marginY].map { y in CGPoint(x: x.rounded(), y: y.rounded()) }
        }
    }

    /// White crosses plus vernier bars: green, RED, green, BLUE, green.
    /// When a channel is aligned, its segment lines up with the green ones.
    private static func drawAlignment(_ context: CGContext, _ w: CGFloat, _ h: CGFloat) {
        let sequence = [green, red, green, blue, green]
        let segment: CGFloat = 18
        for point in anchors(w, h, marginX: 110, marginY: 110) {
            fill(context, white, point.x - 30, point.y, 61, 1)
            fill(context, white, point.x, point.y - 30, 1, 61)
            for (index, color) in sequence.enumerated() {
                let along = CGFloat(index) * segment - 2.5 * segment
                // Vertical bar: judges horizontal error.
                fill(context, color, point.x - 55, point.y + along, 2, segment)
                // Horizontal bar: judges vertical error.
                fill(context, color, point.x + along, point.y + 55, segment, 2)
            }
        }
    }

    private static func drawGrid(_ context: CGContext, _ w: CGFloat, _ h: CGFloat) {
        let step: CGFloat = 60
        for x in stride(from: (w / 2).truncatingRemainder(dividingBy: step), to: w, by: step) {
            fill(context, white, x, 0, 1, h)
        }
        for y in stride(from: (h / 2).truncatingRemainder(dividingBy: step), to: h, by: step) {
            fill(context, white, 0, y, w, 1)
        }
        // Outer frame: all four sides must be visible, otherwise the picture is cropped.
        fill(context, white, 0, 0, w, 1)
        fill(context, white, 0, h - 1, w, 1)
        fill(context, white, 0, 0, 1, h)
        fill(context, white, w - 1, 0, 1, h)
    }

    /// 1 px and 2 px line blocks. Uneven bands or shimmer mean the picture is being rescaled.
    private static func drawFineLines(_ context: CGContext, _ w: CGFloat, _ h: CGFloat) {
        let side: CGFloat = 60
        for point in anchors(w, h, marginX: 150, marginY: 90) {
            for (column, pitch) in [(CGFloat(-1), CGFloat(2)), (CGFloat(1), CGFloat(4))] {
                let left = point.x + column * 65 - side / 2
                for offset in stride(from: CGFloat(0), to: side, by: pitch) {
                    fill(context, white, left + offset, point.y - side - 5, pitch / 2, side)
                    fill(context, white, left, point.y + 5 + offset, side, pitch / 2)
                }
            }
        }
    }

    private static func drawText(_ context: CGContext, _ w: CGFloat, _ h: CGFloat,
                                 ink: UIColor, paper: CGColor) {
        fill(context, paper, 0, 0, w, h)
        for point in anchors(w, h, marginX: 150, marginY: 90) {
            var y = point.y - 50
            for size in [CGFloat(14), 18, 24, 32] {
                label("Sharp text 0123", at: CGPoint(x: point.x - 110, y: y),
                      size: size, color: ink, context: context)
                y += size * 1.2
            }
        }
    }
}
