/// Screenshot <-> screen coordinate mapping.
///
/// CGEvent uses *global display points* with the origin at the top-left of the
/// main display (y grows downward). A screenshot of display D whose bounds are
/// (originX, originY, widthPt, heightPt) saved at (imageW x imageH) pixels maps
/// image pixel (ix, iy) to screen point:
///     x = originX + ix * widthPt / imageW
///     y = originY + iy * heightPt / imageH

public struct Rect: Equatable, Sendable, Codable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct ImageSize: Equatable, Sendable {
    public var width: Int, height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
}

public enum Mapping {
    /// Size to capture at: native pixels (points * backingScale), shrunk so the
    /// longest side is at most `maxSide` (if > 0). Never upscales past native.
    public static func targetSize(pointsWidth: Double, pointsHeight: Double,
                                  backingScale: Double, maxSide: Int) -> ImageSize {
        let nativeW = max(1.0, (pointsWidth * backingScale).rounded())
        let nativeH = max(1.0, (pointsHeight * backingScale).rounded())
        guard maxSide > 0 else { return ImageSize(width: Int(nativeW), height: Int(nativeH)) }
        let longest = max(nativeW, nativeH)
        let s = min(1.0, Double(maxSide) / longest)
        return ImageSize(width: max(1, Int((nativeW * s).rounded())),
                         height: max(1, Int((nativeH * s).rounded())))
    }

    /// Screen points per image pixel along each axis.
    public static func pointsPerPixel(display: Rect, image: ImageSize) -> (x: Double, y: Double) {
        (display.width / Double(image.width), display.height / Double(image.height))
    }

    public static func imageToScreen(_ ix: Double, _ iy: Double, display: Rect, image: ImageSize) -> (x: Double, y: Double) {
        let p = pointsPerPixel(display: display, image: image)
        return (display.x + ix * p.x, display.y + iy * p.y)
    }

    public static func screenToImage(_ sx: Double, _ sy: Double, display: Rect, image: ImageSize) -> (x: Double, y: Double) {
        let p = pointsPerPixel(display: display, image: image)
        return ((sx - display.x) / p.x, (sy - display.y) / p.y)
    }
}
