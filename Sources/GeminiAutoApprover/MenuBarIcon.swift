import AppKit

enum MenuBarIcon {
    static func image(isActive: Bool, hasIssue: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let center = NSPoint(x: 7.5, y: 10)
            let outerRadius: CGFloat = 6.2
            let innerRadius: CGFloat = 1.65

            let star = NSBezierPath()
            star.move(to: NSPoint(x: center.x, y: center.y + outerRadius))
            star.curve(
                to: NSPoint(x: center.x + outerRadius, y: center.y),
                controlPoint1: NSPoint(x: center.x + innerRadius, y: center.y + innerRadius),
                controlPoint2: NSPoint(x: center.x + innerRadius, y: center.y + innerRadius)
            )
            star.curve(
                to: NSPoint(x: center.x, y: center.y - outerRadius),
                controlPoint1: NSPoint(x: center.x + innerRadius, y: center.y - innerRadius),
                controlPoint2: NSPoint(x: center.x + innerRadius, y: center.y - innerRadius)
            )
            star.curve(
                to: NSPoint(x: center.x - outerRadius, y: center.y),
                controlPoint1: NSPoint(x: center.x - innerRadius, y: center.y - innerRadius),
                controlPoint2: NSPoint(x: center.x - innerRadius, y: center.y - innerRadius)
            )
            star.curve(
                to: NSPoint(x: center.x, y: center.y + outerRadius),
                controlPoint1: NSPoint(x: center.x - innerRadius, y: center.y + innerRadius),
                controlPoint2: NSPoint(x: center.x - innerRadius, y: center.y + innerRadius)
            )
            star.close()
            (isActive || hasIssue ? NSColor.labelColor : .black).setFill()
            star.fill()

            let check = NSBezierPath()
            check.move(to: NSPoint(x: 11.2, y: 4.5))
            check.line(to: NSPoint(x: 13, y: 2.7))
            check.line(to: NSPoint(x: 16.5, y: 6.4))
            check.lineWidth = 1.8
            check.lineCapStyle = .round
            check.lineJoinStyle = .round

            let checkColor: NSColor
            if hasIssue {
                checkColor = NSColor(srgbRed: 0.96, green: 0.52, blue: 0.12, alpha: 1)
            } else if isActive {
                checkColor = NSColor(srgbRed: 0.13, green: 0.77, blue: 0.37, alpha: 1)
            } else {
                checkColor = .black
            }
            checkColor.setStroke()
            check.stroke()
            return true
        }
        image.isTemplate = !isActive && !hasIssue
        return image
    }
}
