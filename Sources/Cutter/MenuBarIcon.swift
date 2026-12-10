import AppKit

/// Cutter's icon in the menu bar: a window with its left half filled, which is what
/// Left Half does to one. It is drawn here, as a template image that macOS colours for
/// a light or a dark menu bar.
///
/// The window's corners are rounded to a third of its height, and the filled half sits
/// inside it with the same gap all round and corners that follow the window's.
///
/// It is drawn anew for the screen it is shown on. On a Retina screen the window's
/// outer edge and the filled half lie on whole pixels. On a screen with one pixel to
/// the point, where a line of a point and a quarter would be a blur, the line and the
/// gap are one pixel each.
enum MenuBarIcon {
    /// The size of the image in points. The window stands a point inside it all round.
    static let size = CGSize(width: 18, height: 14)
    static let window = CGRect(x: 1, y: 1, width: 16, height: 12)
    static let cornerRadius: CGFloat = 4

    /// What is drawn, for a screen with this many pixels to the point.
    struct Shape {
        /// The window's outline: the area between its outer and its inner edge.
        var outline: CGPath
        /// The filled left half.
        var pane: CGPath
        var paneFrame: CGRect
        var lineWidth: CGFloat
    }

    static func shape(scale: CGFloat) -> Shape {
        let lineWidth: CGFloat = scale < 2 ? 1 : 1.25
        let gap = lineWidth

        let outline = CGMutablePath()
        outline.addPath(CGPath(roundedRect: window, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        let inside = window.insetBy(dx: lineWidth, dy: lineWidth)
        let insideRadius = cornerRadius - lineWidth
        outline.addPath(CGPath(roundedRect: inside, cornerWidth: insideRadius, cornerHeight: insideRadius, transform: nil))

        // From the gap inside the outline to the middle of the window.
        let room = inside.insetBy(dx: gap, dy: gap)
        let paneFrame = CGRect(x: room.minX, y: room.minY, width: window.midX - room.minX, height: room.height)
        let paneRadius = insideRadius - gap
        let pane = CGPath(roundedRect: paneFrame, cornerWidth: paneRadius, cornerHeight: paneRadius, transform: nil)
        return Shape(outline: outline, pane: pane, paneFrame: paneFrame, lineWidth: lineWidth)
    }

    /// Draws the icon in black into a context whose units are points.
    static func draw(in context: CGContext) {
        // How many pixels the context has to the point.
        let scale = abs(context.ctm.a)
        let shape = shape(scale: scale)
        context.setFillColor(.black)
        context.addPath(shape.outline)
        context.fillPath(using: .evenOdd)
        context.addPath(shape.pane)
        context.fillPath()
    }

    static func makeImage() -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else {
                return false
            }
            draw(in: context)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Cutter"
        return image
    }

    /// The image as it comes out on a screen with this many pixels to the point: black
    /// on nothing. For tests and for drawings of the icon.
    static func bitmap(scale: CGFloat) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            return nil
        }
        // In points, so that the bitmap, and the context made for it, has `scale`
        // pixels to each.
        bitmap.size = size
        guard let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return nil
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        makeImage().draw(in: NSRect(origin: .zero, size: size))
        return bitmap
    }
}
