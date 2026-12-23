import UIKit

/// The three pointers on the glasses: arrow, pointing hand (over something clickable)
/// and open hand (while dragging). Dark with a white rim, drawn on a 32 x 32 grid.
enum CursorShape {
    case arrow, hand, grab

    /// The point of the drawing that sits on the pointer position.
    var hotSpot: CGPoint {
        switch self {
        case .arrow: CGPoint(x: 5, y: 4)
        case .hand: CGPoint(x: 13, y: 4)
        case .grab: CGPoint(x: 16, y: 16)
        }
    }

    /// White slits that separate the fingers.
    var slits: UIBezierPath {
        let lines: [(CGFloat, CGFloat, CGFloat)] = switch self {
        case .arrow: []
        case .hand: [(15.5, 12, 20), (20, 13, 20), (24.5, 14.5, 20)]
        case .grab: [(12, 7, 17), (16.5, 5, 17), (21, 7.5, 17)]
        }
        let path = UIBezierPath()
        for (x, top, bottom) in lines {
            path.move(to: CGPoint(x: x, y: top))
            path.addLine(to: CGPoint(x: x, y: bottom))
        }
        return path
    }

    var path: UIBezierPath {
        let path = UIBezierPath()
        func capsule(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            path.append(UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: w / 2))
        }
        func thumb(from: CGPoint, to: CGPoint) {
            let length = hypot(to.x - from.x, to.y - from.y)
            let part = UIBezierPath(roundedRect: CGRect(x: -2.5, y: -2.5, width: length + 5, height: 5), cornerRadius: 2.5)
            part.apply(CGAffineTransform(rotationAngle: atan2(to.y - from.y, to.x - from.x)))
            part.apply(CGAffineTransform(translationX: from.x, y: from.y))
            path.append(part)
        }
        switch self {
        case .arrow:
            path.move(to: CGPoint(x: 5, y: 4))
            path.addLine(to: CGPoint(x: 28, y: 22))
            path.addLine(to: CGPoint(x: 15, y: 21))
            path.addLine(to: CGPoint(x: 6, y: 30))
            path.close()
        case .hand:
            capsule(10.5, 2, 5, 19)
            capsule(15.5, 11, 4.5, 11)
            capsule(20, 12.5, 4.5, 10)
            capsule(24.5, 14, 4, 9)
            path.append(UIBezierPath(roundedRect: CGRect(x: 10.5, y: 17, width: 18, height: 13), cornerRadius: 4))
            thumb(from: CGPoint(x: 6, y: 18), to: CGPoint(x: 13, y: 26))
        case .grab:
            capsule(7.5, 7, 4.5, 15)
            capsule(12, 3, 4.5, 18)
            capsule(16.5, 4, 4.5, 17)
            capsule(21, 6.5, 4.5, 15)
            path.append(UIBezierPath(roundedRect: CGRect(x: 7.5, y: 16, width: 18, height: 14), cornerRadius: 7))
            thumb(from: CGPoint(x: 5, y: 18), to: CGPoint(x: 11, y: 25))
        }
        return path
    }
}

final class CursorView: UIView {
    private let rim = CAShapeLayer()
    private let fill = CAShapeLayer()
    private let slits = CAShapeLayer()
    private var shape = CursorShape.arrow
    private var point = CGPoint.zero
    private let scale: CGFloat = 1.15

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
        isUserInteractionEnabled = false
        rim.strokeColor = UIColor.white.cgColor
        rim.fillColor = UIColor.white.cgColor
        rim.lineWidth = 4.5
        rim.lineJoin = .round
        rim.shadowOpacity = 0.45
        rim.shadowRadius = 3
        rim.shadowOffset = CGSize(width: 0, height: 2)
        fill.fillColor = UIColor(red: 0.12, green: 0.12, blue: 0.16, alpha: 1).cgColor
        fill.strokeColor = fill.fillColor
        fill.lineWidth = 0.5
        fill.lineJoin = .round
        layer.addSublayer(rim)
        layer.addSublayer(fill)
        slits.strokeColor = UIColor.white.cgColor
        slits.lineWidth = 1.2
        slits.lineCap = .round
        layer.addSublayer(slits)
        transform = CGAffineTransform(scaleX: scale, y: scale)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(point: CGPoint, shape: CursorShape) {
        self.point = point
        if shape != self.shape {
            self.shape = shape
            apply()
        }
        place()
    }

    /// A short press-in, so a click is visible.
    func pulse() {
        let press = CABasicAnimation(keyPath: "transform.scale")
        press.fromValue = scale * 0.7
        press.toValue = scale
        press.duration = 0.18
        layer.add(press, forKey: "press")
    }

    private func apply() {
        rim.path = shape.path.cgPath
        fill.path = shape.path.cgPath
        slits.path = shape.slits.cgPath
        place()
    }

    private func place() {
        // Scaling is about the centre (16, 16).
        center = CGPoint(x: point.x + (16 - shape.hotSpot.x) * scale,
                         y: point.y + (16 - shape.hotSpot.y) * scale)
    }
}
