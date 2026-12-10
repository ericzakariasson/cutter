import AppKit
import Testing

@testable import Cutter

/// The icon is drawn into bitmaps of the test's own. Nothing is put in the menu bar.
@MainActor
@Suite struct MenuBarIconTests {
    /// How much of each pixel is covered, row by row from the top.
    private struct Pixels {
        let bitmap: NSBitmapImageRep

        var width: Int { bitmap.pixelsWide }
        var height: Int { bitmap.pixelsHigh }

        subscript(x: Int, y: Int) -> CGFloat {
            bitmap.colorAt(x: x, y: y)?.alphaComponent ?? -1
        }

        func isOn(_ x: Int, _ y: Int) -> Bool {
            self[x, y] > 0.99
        }

        func isOff(_ x: Int, _ y: Int) -> Bool {
            (0..<0.01).contains(self[x, y])
        }
    }

    private func pixels(scale: CGFloat) throws -> Pixels {
        Pixels(bitmap: try #require(MenuBarIcon.bitmap(scale: scale)))
    }

    @Test func itIsATemplateImageCalledCutter() {
        let image = MenuBarIcon.makeImage()
        // A template: macOS colours it for a light or a dark menu bar.
        #expect(image.isTemplate)
        #expect(image.accessibilityDescription == "Cutter")
        #expect(image.size == MenuBarIcon.size)
    }

    /// The symbol it took the place of had this size, so the icon stands where it stood.
    @Test func itHasTheSizeOfTheSymbolItReplaced() throws {
        let symbol = try #require(NSImage(systemSymbolName: "rectangle.lefthalf.inset.filled", accessibilityDescription: nil))
        #expect(MenuBarIcon.size == symbol.size)
        #expect(MenuBarIcon.size.height <= NSStatusBar.system.thickness)
    }

    @Test func theWindowIsCentredWithAPointToSpare() {
        let window = MenuBarIcon.window
        #expect(window.midX == MenuBarIcon.size.width / 2)
        #expect(window.midY == MenuBarIcon.size.height / 2)
        #expect(window.minX == 1)
        #expect(window.minY == 1)
    }

    // MARK: Rounding

    @Test func theCornersAreRoundedToAThirdOfTheHeight() {
        #expect(MenuBarIcon.cornerRadius == MenuBarIcon.window.height / 3)
    }

    /// Seen in the pixels of a Retina screen: half a point to a point in from each
    /// corner of the window, both ways, there is nothing. A corner radius under 3.4
    /// points would reach that pixel; the symbol this replaced had one under 2.
    @Test func theOuterCornersAreCutWellIntoTheWindow() throws {
        let icon = try pixels(scale: 2)
        let (left, right, top, bottom) = (2, icon.width - 3, 2, icon.height - 3)
        for (x, y) in [(left, top), (right, top), (left, bottom), (right, bottom)] {
            #expect(icon.isOff(x, y), "corner pixel \(x), \(y)")
        }
        for (x, y) in [(left + 1, top + 1), (right - 1, top + 1), (left + 1, bottom - 1), (right - 1, bottom - 1)] {
            #expect(icon.isOff(x, y), "second pixel on the diagonal, \(x), \(y)")
        }
        // Further along the diagonal the outline is met.
        #expect(icon[left + 3, top + 3] > 0.9)
    }

    /// The filled half has rounded corners too, all four, and they follow the window's:
    /// its radius is the window's less the line and the gap.
    @Test func theFilledHalfIsRoundedAsTheWindowIs() throws {
        let shape = MenuBarIcon.shape(scale: 2)
        let frame = shape.paneFrame
        let icon = try pixels(scale: 2)
        let (left, right) = (Int(frame.minX * 2), Int(frame.maxX * 2) - 1)
        let (top, bottom) = (Int(frame.minY * 2), Int(frame.maxY * 2) - 1)
        for (x, y) in [(left, top), (right, top), (left, bottom), (right, bottom)] {
            #expect(icon[x, y] < 0.5, "corner pixel of the filled half, \(x), \(y)")
        }
        for (x, y) in [(left + 1, top + 1), (right - 1, top + 1), (left + 1, bottom - 1), (right - 1, bottom - 1)] {
            #expect(icon[x, y] > 0.9, "inside the corner of the filled half, \(x), \(y)")
        }
        // Its sides are straight between the corners.
        #expect(icon.isOn(left, icon.height / 2))
        #expect(icon.isOn(right, icon.height / 2))
        #expect(icon.isOn((left + right) / 2, top))
    }

    // MARK: What it shows

    /// Unmistakably Left Half: the outline of a window, its left half filled up to the
    /// middle, its right half empty.
    @Test func itIsAWindowWithItsLeftHalfFilled() throws {
        let icon = try pixels(scale: 2)
        let middle = icon.height / 2
        let shape = MenuBarIcon.shape(scale: 2)

        #expect(shape.paneFrame.maxX == MenuBarIcon.window.midX)
        #expect(shape.paneFrame == CGRect(x: 3.5, y: 3.5, width: 5.5, height: 7))
        // The whole of the filled half's inside.
        for x in 8..<17 {
            for y in 8..<20 {
                #expect(icon.isOn(x, y), "filled half at \(x), \(y)")
            }
        }
        // The right half inside the outline: all of it up to where the outline's
        // corners begin to turn, and from there on the rows between the corners.
        for x in 18..<31 {
            for y in (x < 26 ? 5..<23 : 10..<18) {
                #expect(icon.isOff(x, y), "right half at \(x), \(y)")
            }
        }
        // The outline on both sides.
        #expect(icon.isOn(2, middle))
        #expect(icon.isOn(icon.width - 3, middle))
        #expect(icon.isOn(icon.width / 2, 2))
        #expect(icon.isOn(icon.width / 2, icon.height - 3))
    }

    /// The gap between the outline and the filled half is as wide as the line, on all
    /// three sides where they meet.
    @Test(arguments: [1, 2] as [CGFloat])
    func theGapIsAsWideAsTheLineAllRound(_ scale: CGFloat) {
        let shape = MenuBarIcon.shape(scale: scale)
        let inside = MenuBarIcon.window.insetBy(dx: shape.lineWidth, dy: shape.lineWidth)
        #expect(shape.paneFrame.minX - inside.minX == shape.lineWidth)
        #expect(shape.paneFrame.minY - inside.minY == shape.lineWidth)
        #expect(inside.maxY - shape.paneFrame.maxY == shape.lineWidth)
    }

    @Test(arguments: [1, 2] as [CGFloat])
    func nothingIsDrawnOutsideTheWindow(_ scale: CGFloat) throws {
        let icon = try pixels(scale: scale)
        #expect(icon.width == Int(18 * scale))
        #expect(icon.height == Int(14 * scale))
        let margin = Int(scale)
        for x in 0..<icon.width {
            for y in 0..<icon.height where x < margin || y < margin || x >= icon.width - margin || y >= icon.height - margin {
                #expect(icon.isOff(x, y), "outside the window at \(x), \(y)")
            }
        }
    }

    @Test(arguments: [1, 2] as [CGFloat])
    func itIsTheSameUpsideDownAndItsOutlineTheSameMirrored(_ scale: CGFloat) throws {
        let icon = try pixels(scale: scale)
        for x in 0..<icon.width {
            for y in 0..<icon.height / 2 {
                #expect(abs(icon[x, y] - icon[x, icon.height - 1 - y]) < 0.02, "top and bottom at \(x), \(y)")
            }
        }
        // Above the filled half there is only the outline.
        for y in 0..<Int(3 * scale) {
            for x in 0..<icon.width / 2 {
                #expect(abs(icon[x, y] - icon[icon.width - 1 - x, y]) < 0.02, "left and right at \(x), \(y)")
            }
        }
    }

    // MARK: Crisp at both sizes

    /// On a Retina screen the window's outer edge and the filled half lie on whole
    /// pixels: a pixel there is all on, and the one beside it all off.
    @Test func onARetinaScreenTheEdgesLieOnWholePixels() throws {
        let icon = try pixels(scale: 2)
        let middle = icon.height / 2
        #expect(MenuBarIcon.shape(scale: 2).lineWidth == 1.25)

        // Along the middle row, from the left: nothing, the line, the gap, the filled
        // half, the empty half, the line, nothing.
        #expect(icon.isOff(1, middle))
        #expect(icon.isOn(2, middle))
        #expect(icon.isOn(3, middle))
        // A line of a point and a quarter is two pixels and half of a third.
        #expect((0.4...0.6).contains(icon[4, middle]))
        #expect(icon.isOff(5, middle))
        #expect(icon.isOff(6, middle))
        #expect(icon.isOn(7, middle))
        #expect(icon.isOn(17, middle))
        #expect(icon.isOff(18, middle))
        #expect(icon.isOn(icon.width - 3, middle))
        #expect(icon.isOff(icon.width - 2, middle))

        // Down the middle column, through the empty half.
        let column = icon.width / 2 + 4
        #expect(icon.isOff(column, 1))
        #expect(icon.isOn(column, 2))
        #expect(icon.isOn(column, 3))
        #expect(icon.isOff(column, 5))
        #expect(icon.isOn(column, icon.height - 3))
        #expect(icon.isOff(column, icon.height - 2))
    }

    /// With one pixel to the point, the line and the gap are one pixel each, so every
    /// pixel along a straight run is all on or all off.
    @Test func withOnePixelToThePointLinesAreWholePixels() throws {
        let icon = try pixels(scale: 1)
        let shape = MenuBarIcon.shape(scale: 1)
        #expect(shape.lineWidth == 1)
        #expect(shape.paneFrame == CGRect(x: 3, y: 3, width: 6, height: 8))

        let on = "#", off = " "
        func row(_ y: Int) -> String {
            (0..<icon.width).map { icon.isOn($0, y) ? on : (icon.isOff($0, y) ? off : "?") }.joined()
        }
        func column(_ x: Int) -> String {
            (0..<icon.height).map { icon.isOn(x, $0) ? on : (icon.isOff(x, $0) ? off : "?") }.joined()
        }
        // The middle rows, between the rounded corners: line, gap, filled half, empty
        // half, line.
        for y in 5...8 {
            #expect(row(y) == " # ######       # ", "row \(y)")
        }
        // The middle columns: through the filled half, and through the empty one.
        #expect(column(6) == " # ######## # ")
        #expect(column(12) == " #          # ")
    }

    @Test func theLineIsChosenByThePixelsToThePoint() {
        #expect(MenuBarIcon.shape(scale: 1).lineWidth == 1)
        #expect(MenuBarIcon.shape(scale: 1.5).lineWidth == 1)
        #expect(MenuBarIcon.shape(scale: 2).lineWidth == 1.25)
        #expect(MenuBarIcon.shape(scale: 3).lineWidth == 1.25)
        #expect(MenuBarIcon.shape(scale: 16).lineWidth == 1.25)
    }

    // MARK: Drawing it to files

    @Test func theIconIsWrittenAtThreeSizes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CutterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(CommandLineTool.run(["--snapshot-menu-bar-icon", folder.path]) == 0)

        for (name, width, height) in [("menu-bar-icon@1x.png", 18, 14), ("menu-bar-icon@2x.png", 36, 28), ("menu-bar-icon@32x.png", 576, 448)] {
            let drawn = try #require(NSBitmapImageRep(data: Data(contentsOf: folder.appendingPathComponent(name))))
            #expect(drawn.pixelsWide == width)
            #expect(drawn.pixelsHigh == height)
        }
        #expect(CommandLineTool.run(["--snapshot-menu-bar-icon"]) == 2)
    }
}
