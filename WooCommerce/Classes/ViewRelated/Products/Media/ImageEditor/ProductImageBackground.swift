import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// What the subject of a product image is placed over.
enum ProductImageBackground: Hashable, Sendable {
    case color(ProductImageBackgroundColor)
    case pattern(ProductImageBackgroundPattern)
    case photo(ProductImageBackgroundPhoto)

    static let white = ProductImageBackground.color(.white)

    static let presets: [ProductImageBackground] = ProductImageBackgroundColor.allCases.map { .color($0) }
        + ProductImageBackgroundPattern.allCases.map { .pattern($0) }
}

enum ProductImageBackgroundColor: CaseIterable, Sendable {
    case white
    case lightGray
    case cream
    case blush
    case sky
    case sage
    case charcoal

    var ciColor: CIColor {
        switch self {
        case .white:
            CIColor(red: 1, green: 1, blue: 1)
        case .lightGray:
            CIColor(red: 0.93, green: 0.93, blue: 0.94)
        case .cream:
            CIColor(red: 0.98, green: 0.95, blue: 0.89)
        case .blush:
            CIColor(red: 0.98, green: 0.87, blue: 0.88)
        case .sky:
            CIColor(red: 0.84, green: 0.92, blue: 0.98)
        case .sage:
            CIColor(red: 0.85, green: 0.91, blue: 0.84)
        case .charcoal:
            CIColor(red: 0.15, green: 0.15, blue: 0.17)
        }
    }
}

enum ProductImageBackgroundPattern: CaseIterable, Sendable {
    /// Bright in the middle and darker towards the edges, like a lit backdrop.
    case spotlight
    case sunrise
    case stripes
    case checkerboard
    case dots
}

/// A photo picked as a background. Two picks of the same photo are different backgrounds.
struct ProductImageBackgroundPhoto: Hashable, @unchecked Sendable {
    let id: UUID
    /// Upright, and within the size limit of the editor.
    let image: CIImage

    init(id: UUID = UUID(), image: CIImage) {
        self.id = id
        self.image = image
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Rendering

extension ProductImageBackground {
    /// An opaque image of the background that covers `extent`.
    func image(covering extent: CGRect) -> CIImage {
        let image: CIImage? = switch self {
        case .color(let color):
            CIImage(color: color.ciColor)
        case .pattern(let pattern):
            pattern.image(covering: extent)
        case .photo(let photo):
            Self.filling(extent, with: photo.image)
        }
        return (image ?? CIImage(color: .white)).cropped(to: extent)
    }

    /// Scales the image so that it covers the extent, and keeps its centre in the middle.
    private static func filling(_ extent: CGRect, with image: CIImage) -> CIImage? {
        let imageExtent = image.extent
        guard imageExtent.isEmpty == false, imageExtent.isInfinite == false else {
            return nil
        }
        let scale = max(extent.width / imageExtent.width, extent.height / imageExtent.height)
        // Without the clamping, the pixels at the edges that the image only just reaches are partly transparent.
        return image
            .clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -imageExtent.midX, y: -imageExtent.midY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
            .transformed(by: CGAffineTransform(translationX: extent.midX, y: extent.midY))
    }
}

private extension ProductImageBackgroundPattern {
    /// Every size is a fraction of the extent so that the pattern looks the same whatever the photo's resolution.
    func image(covering extent: CGRect) -> CIImage? {
        let center = CGPoint(x: extent.midX, y: extent.midY)
        let shortestSide = min(extent.width, extent.height)

        switch self {
        case .spotlight:
            let gradient = CIFilter.radialGradient()
            gradient.center = center
            gradient.radius0 = 0
            gradient.radius1 = Float(max(extent.width, extent.height) * Constants.spotlightRadius)
            gradient.color0 = CIColor(red: 1, green: 1, blue: 1)
            gradient.color1 = CIColor(red: 0.8, green: 0.8, blue: 0.82)
            return gradient.outputImage
        case .sunrise:
            let gradient = CIFilter.linearGradient()
            gradient.point0 = CGPoint(x: extent.midX, y: extent.maxY)
            gradient.point1 = CGPoint(x: extent.midX, y: extent.minY)
            gradient.color0 = CIColor(red: 1, green: 0.93, blue: 0.8)
            gradient.color1 = CIColor(red: 0.98, green: 0.76, blue: 0.78)
            return gradient.outputImage
        case .stripes:
            let stripes = CIFilter.stripesGenerator()
            stripes.center = center
            stripes.width = Float(shortestSide * Constants.stripeWidth)
            stripes.sharpness = 1
            stripes.color0 = CIColor(red: 1, green: 1, blue: 1)
            stripes.color1 = CIColor(red: 0.84, green: 0.92, blue: 0.98)
            return stripes.outputImage
        case .checkerboard:
            let checkerboard = CIFilter.checkerboardGenerator()
            checkerboard.center = center
            checkerboard.width = Float(shortestSide * Constants.checkWidth)
            checkerboard.sharpness = 1
            checkerboard.color0 = CIColor(red: 1, green: 1, blue: 1)
            checkerboard.color1 = CIColor(red: 0.9, green: 0.9, blue: 0.91)
            return checkerboard.outputImage
        case .dots:
            // There is no generator for dots, so one dot on its square of background is repeated.
            let spacing = shortestSide * Constants.dotSpacing
            let radius = spacing * Constants.dotRadius
            let dot = CIFilter.radialGradient()
            dot.center = CGPoint(x: spacing / 2, y: spacing / 2)
            // The gap between the radii is where the dot fades into the background, which smooths its edge.
            dot.radius0 = Float(radius * (1 - Constants.dotEdge))
            dot.radius1 = Float(radius * (1 + Constants.dotEdge))
            dot.color0 = CIColor(red: 0.85, green: 0.91, blue: 0.84)
            dot.color1 = CIColor(red: 0.98, green: 0.95, blue: 0.89)
            let tile = CIFilter.affineTile()
            tile.inputImage = dot.outputImage?
                .cropped(to: CGRect(x: 0, y: 0, width: spacing, height: spacing))
                .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            tile.transform = .identity
            return tile.outputImage
        }
    }

    enum Constants {
        /// Fraction of the longest side, beyond the corners so that they do not go flat.
        static let spotlightRadius: CGFloat = 0.75
        /// Fractions of the shortest side.
        static let stripeWidth: CGFloat = 1 / 16
        static let checkWidth: CGFloat = 1 / 12
        static let dotSpacing: CGFloat = 1 / 12
        /// Fractions of the spacing between dots, and of the dot's radius.
        static let dotRadius: CGFloat = 0.25
        static let dotEdge: CGFloat = 0.1
    }
}
