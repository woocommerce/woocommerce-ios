import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// The edits applied on top of background removal, which is always on. An edit at 0 is off.
struct ProductImageEdits: Equatable, Sendable {
    var background = ProductImageBackground.white
    /// How far the image moves towards its auto-adjusted version: 1 applies the adjustments as they are, and more exaggerates them.
    var enhanceAmount = 0.0
    /// From -1 to 1, the darkest to the brightest.
    var exposure = 0.0
    /// From -1 to 1, the flattest to the starkest.
    var contrast = 0.0
    /// From -1 to 1, gray to the most vivid.
    var saturation = 0.0
    /// How dark the shadow is where it is darkest, up to 1.
    var shadowOpacity = 0.0
}

/// What is known about an image once its subject has been found. Rendering with different edits reuses it.
struct ProductImageCutout: @unchecked Sendable {
    let source: CIImage
    /// The source with the auto adjustments applied. The adjustments come from analysing the image, which is done once.
    let enhancedSource: CIImage
    /// White where the subject is, with the same extent as `source`.
    let mask: CIImage
    /// Bounding box of the subject in Core Image coordinates, which shadows are sized from.
    let subjectBounds: CGRect
}

protocol ProductImageBackgroundRemoverProtocol: Sendable {
    /// Finds the subject of the image. Throws `noSubjectDetected` when there is none.
    func prepare(_ image: UIImage) async throws -> ProductImageCutout

    /// Returns an opaque image with the subject over the background of the edits, with the edits applied.
    func render(_ cutout: ProductImageCutout, edits: ProductImageEdits) async throws -> UIImage

    /// Makes a photo usable as a background.
    func prepareBackground(_ image: UIImage) async throws -> ProductImageBackgroundPhoto

    /// Returns a small square image of the background, to choose it from.
    func thumbnail(of background: ProductImageBackground) async throws -> UIImage
}

enum ProductImageBackgroundRemoverError: Error {
    case noSubjectDetected
    case processingFailed
}

/// Removes the background of an image on device with Vision's foreground instance mask.
final class ProductImageBackgroundRemover: ProductImageBackgroundRemoverProtocol {
    /// The enhancement is mixed in several steps, which a floating point format keeps from rounding at each one.
    private let context = CIContext(options: [.workingFormat: CIFormat.RGBAh])

    func prepare(_ image: UIImage) async throws -> ProductImageCutout {
        let context = context
        return try await Task.detached(priority: .userInitiated) {
            try Self.prepare(image, context: context)
        }.value
    }

    func render(_ cutout: ProductImageCutout, edits: ProductImageEdits) async throws -> UIImage {
        let context = context
        return try await Task.detached(priority: .userInitiated) {
            let output = Self.compose(cutout, edits: edits)
            guard let cgImage = context.createCGImage(output, from: cutout.source.extent) else {
                throw ProductImageBackgroundRemoverError.processingFailed
            }
            return UIImage(cgImage: cgImage)
        }.value
    }

    func prepareBackground(_ image: UIImage) async throws -> ProductImageBackgroundPhoto {
        try await Task.detached(priority: .userInitiated) {
            guard let input = Self.uprightImage(from: image) else {
                throw ProductImageBackgroundRemoverError.processingFailed
            }
            return ProductImageBackgroundPhoto(image: CIImage(cgImage: input))
        }.value
    }

    func thumbnail(of background: ProductImageBackground) async throws -> UIImage {
        let context = context
        return try await Task.detached(priority: .userInitiated) {
            let extent = CGRect(x: 0, y: 0, width: Constants.thumbnailDimension, height: Constants.thumbnailDimension)
            guard let cgImage = context.createCGImage(background.image(covering: extent), from: extent) else {
                throw ProductImageBackgroundRemoverError.processingFailed
            }
            return UIImage(cgImage: cgImage)
        }.value
    }
}

// MARK: - Rendering

extension ProductImageBackgroundRemover {
    static func compose(_ cutout: ProductImageCutout, edits: ProductImageEdits) -> CIImage {
        let extent = cutout.source.extent
        var background = edits.background.image(covering: extent)

        if edits.shadowOpacity > 0, let shadowMask = shadowMask(for: cutout, opacity: edits.shadowOpacity) {
            let shadow = CIFilter.blendWithRedMask()
            shadow.inputImage = CIImage(color: .black).cropped(to: extent)
            shadow.backgroundImage = background
            shadow.maskImage = shadowMask
            background = shadow.outputImage ?? background
        }

        let subject = CIFilter.blendWithRedMask()
        subject.inputImage = adjusted(enhancedSource(of: cutout, amount: edits.enhanceAmount), edits: edits)
        subject.backgroundImage = background
        subject.maskImage = trimmingEdge(of: cutout.mask)
        return (subject.outputImage ?? background).cropped(to: extent)
    }

    /// Moves the source towards its auto-adjusted version by `amount`, and past it above 1.
    static func enhancedSource(of cutout: ProductImageCutout, amount: Double) -> CIImage {
        let source = cutout.source
        let enhanced = cutout.enhancedSource
        guard amount > 0 else {
            return source
        }
        guard amount > 1 else {
            let mix = CIFilter.mix()
            mix.inputImage = enhanced
            mix.backgroundImage = source
            mix.amount = Float(amount)
            return mix.outputImage ?? enhanced
        }
        // `enhanced + (enhanced - source) * (amount - 1)`, with the channels that get brighter and the ones that get
        // darker handled apart. Every step then stays within 0...1, so the result does not rely on the renderer
        // keeping values outside of it.
        let excess = amount - 1
        let sum = CIFilter.additionCompositing()
        sum.inputImage = scalingColors(of: subtracting(source, from: enhanced), by: excess)
        sum.backgroundImage = enhanced
        // Both images are opaque, so their alphas add up to 2.
        let brightened = (sum.outputImage ?? enhanced).settingAlphaOne(in: source.extent).applyingFilter("CIColorClamp")
        return subtracting(scalingColors(of: subtracting(enhanced, from: source), by: excess), from: brightened)
    }

    /// Applies the exposure, contrast and saturation of the edits. The image is returned as it is when they are all 0.
    static func adjusted(_ image: CIImage, edits: ProductImageEdits) -> CIImage {
        var output = image
        if edits.exposure != 0 {
            let exposure = CIFilter.exposureAdjust()
            exposure.inputImage = output
            exposure.ev = Float(edits.exposure * AdjustmentConstants.maxExposure)
            output = (exposure.outputImage ?? output).applyingFilter("CIColorClamp")
        }
        if edits.contrast != 0 || edits.saturation != 0 {
            // Contrast pivots around the middle of the range. Images are processed in linear light, where the middle
            // is a light gray, so the pivot is moved to the middle gray of the encoded image that people see.
            let controls = CIFilter.colorControls()
            controls.inputImage = output.applyingFilter("CILinearToSRGBToneCurve")
            controls.contrast = Float(1 + edits.contrast * AdjustmentConstants.maxContrastChange)
            controls.saturation = Float(1 + edits.saturation)
            output = (controls.outputImage ?? output).applyingFilter("CIColorClamp").applyingFilter("CISRGBToneCurveToLinear")
        }
        return output
    }

    /// `image - other` for each channel, and 0 where that is negative.
    static func subtracting(_ other: CIImage, from image: CIImage) -> CIImage {
        let difference = CIFilter.subtractBlendMode()
        difference.inputImage = other
        difference.backgroundImage = image
        return (difference.outputImage ?? image).applyingFilter("CIColorClamp")
    }

    static func scalingColors(of image: CIImage, by factor: Double) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = image
        matrix.rVector = CIVector(x: factor, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: factor, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: factor, w: 0)
        return matrix.outputImage ?? image
    }

    /// The area the shadow darkens: a blurred copy of the subject's silhouette, shifted down.
    /// It is a mask whose red channel is the shadow's opacity.
    /// Every size is a fraction of the subject's size so that the look does not depend on the photo's resolution.
    static func shadowMask(for cutout: ProductImageCutout, opacity: Double) -> CIImage? {
        let bounds = cutout.subjectBounds
        guard bounds.isEmpty == false else {
            return nil
        }
        let subjectSize = (bounds.width + bounds.height) / 2

        // Core Image's y axis points up, so a negative offset moves the shadow down.
        return cutout.mask
            .transformed(by: CGAffineTransform(translationX: 0, y: -subjectSize * ShadowConstants.offset))
            .applyingGaussianBlur(sigma: subjectSize * ShadowConstants.blur)
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: opacity, y: 0, z: 0, w: 0)])
            .cropped(to: cutout.source.extent)
    }

    /// The bounding box of the white area of a mask, in Core Image coordinates. Empty when the mask has no white area.
    static func subjectBounds(of mask: CIImage, context: CIContext) -> CGRect {
        let extent = mask.extent
        let longestSide = max(extent.width, extent.height)
        guard longestSide > 0, extent.isInfinite == false else {
            return .zero
        }
        // A small copy is enough to find the box, and keeps the scan cheap.
        let scale = min(1, Constants.boundsScanDimension / longestSide)
        let width = max(1, Int((extent.width * scale).rounded(.down)))
        let height = max(1, Int((extent.height * scale).rounded(.down)))
        let small = mask
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / extent.width, y: CGFloat(height) / extent.height))

        var pixels = [UInt8](repeating: 0, count: width * height)
        context.render(small,
                       toBitmap: &pixels,
                       rowBytes: width,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .R8,
                       colorSpace: nil)

        var minX = width, maxX = -1, minRow = height, maxRow = -1
        for row in 0..<height {
            for column in 0..<width where pixels[row * width + column] > Constants.maskThreshold {
                minX = min(minX, column)
                maxX = max(maxX, column)
                minRow = min(minRow, row)
                maxRow = max(maxRow, row)
            }
        }
        guard maxX >= minX, maxRow >= minRow else {
            return .zero
        }
        // The bitmap's first row is the top of the image, while Core Image's origin is at the bottom.
        let scaleX = extent.width / CGFloat(width)
        let scaleY = extent.height / CGFloat(height)
        return CGRect(x: extent.minX + CGFloat(minX) * scaleX,
                      y: extent.minY + CGFloat(height - 1 - maxRow) * scaleY,
                      width: CGFloat(maxX - minX + 1) * scaleX,
                      height: CGFloat(maxRow - minRow + 1) * scaleY)
    }
}

// MARK: - Edges

extension ProductImageBackgroundRemover {
    /// Cuts off the outer part of the mask's edge. The edge is a soft band several pixels wide, as the mask Vision
    /// produces is 512 px whatever the size of the image, and the outer part of the band lies over the background.
    static func trimmingEdge(of mask: CIImage) -> CIImage {
        remappingGray(of: mask, from: EdgeConstants.trimmedBelow, to: EdgeConstants.solidAbove)
    }

    /// Replaces the colors around the subject with the subject's own, spread outwards. The pixels along the edge are
    /// part subject and part background, which shows as a fringe once the background is another one.
    static func cleaningEdge(of source: CIImage, mask: CIImage) -> CIImage {
        let extent = source.extent
        let longestSide = max(extent.width, extent.height)
        let sigma = longestSide * EdgeConstants.spread
        let inset = mask.clampedToExtent()
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: longestSide * EdgeConstants.coreInset])
            .cropped(to: extent)
        let core = remappingGray(of: inset, from: EdgeConstants.coreBelow, to: EdgeConstants.solidAbove)

        // Blurring the core with the rest transparent averages the colors of the core alone. Making the result opaque
        // divides the colors by how much of the core each pixel got, which the context's floating point format keeps precise.
        let spread = blending(source, over: CIImage(color: .clear).cropped(to: extent), mask: core)
            .applyingGaussianBlur(sigma: sigma)
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                          "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .cropped(to: extent)
        // Too far from the core for its colors to apply, the source keeps its own, as does a detail too thin to have a core.
        let reach = remappingGray(of: core.applyingGaussianBlur(sigma: sigma).cropped(to: extent), from: 0, to: EdgeConstants.minimumCoverage)
        return blending(source, over: blending(spread, over: source, mask: reach), mask: core)
    }

    /// Maps `low...high` of a gray image to black to white, in an opaque image.
    private static func remappingGray(of image: CIImage, from low: CGFloat, to high: CGFloat) -> CIImage {
        let scale = CIVector(x: 1 / (high - low), y: 0, z: 0, w: 0)
        let bias = -low / (high - low)
        return image
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": scale,
                                                          "inputGVector": scale,
                                                          "inputBVector": scale,
                                                          "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                          "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1)])
            .applyingFilter("CIColorClamp")
            .cropped(to: image.extent)
    }

    private static func blending(_ image: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
        let filter = CIFilter.blendWithRedMask()
        filter.inputImage = image
        filter.backgroundImage = background
        filter.maskImage = mask
        return (filter.outputImage ?? image).cropped(to: image.extent)
    }
}

// MARK: - Preparation

private extension ProductImageBackgroundRemover {
    enum Constants {
        /// Bounds memory use, and matches the limit on Android. The mask Vision produces is 512 px whatever the input size.
        static let maxDimension: CGFloat = 2048
        static let boundsScanDimension: CGFloat = 256
        static let maskThreshold: UInt8 = 127
        /// Enough for a swatch of the minimum tap target size on a 3x screen.
        static let thumbnailDimension: CGFloat = 132
    }

    /// Chosen by comparing results on product photos. Sizes are fractions of the image's longest side,
    /// which the width of the mask's edge grows with.
    enum EdgeConstants {
        static let trimmedBelow: CGFloat = 0.4
        static let coreBelow: CGFloat = 0.85
        static let solidAbove: CGFloat = 0.95
        static let coreInset: CGFloat = 2.0 / 2048
        static let spread: CGFloat = 4.0 / 2048
        /// The share of the core a pixel needs within the spread for the core's colors to apply to it.
        static let minimumCoverage: CGFloat = 0.01
    }

    enum ShadowConstants {
        /// Fraction of the subject's size.
        static let offset: CGFloat = 0.03
        /// Fraction of the subject's size.
        static let blur: CGFloat = 0.03
    }

    enum AdjustmentConstants {
        /// In stops, at either end of the exposure.
        static let maxExposure = 1.0
        /// How far the contrast moves from 1, where the image is unchanged, at either end.
        static let maxContrastChange = 0.5
    }

    static func prepare(_ image: UIImage, context: CIContext) throws -> ProductImageCutout {
        guard let input = uprightImage(from: image) else {
            throw ProductImageBackgroundRemoverError.processingFailed
        }

        let handler = VNImageRequestHandler(cgImage: input, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])

        guard let observation = request.results?.first, observation.allInstances.isEmpty == false else {
            throw ProductImageBackgroundRemoverError.noSubjectDetected
        }
        let maskBuffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)

        let original = CIImage(cgImage: input)
        // The mask's values are how much of each pixel is subject. Read as colors they would be darkened, thinning the edge.
        let mask = CIImage(cvPixelBuffer: maskBuffer, options: [.colorSpace: NSNull()])
        // Rendered here, so that the edge is cleaned once and not each time the edits change.
        guard let cleaned = context.createCGImage(cleaningEdge(of: original, mask: mask), from: original.extent) else {
            throw ProductImageBackgroundRemoverError.processingFailed
        }
        let source = CIImage(cgImage: cleaned)
        return ProductImageCutout(source: source,
                                  enhancedSource: enhanced(source),
                                  mask: mask,
                                  subjectBounds: subjectBounds(of: mask, context: context))
    }

    static func enhanced(_ image: CIImage) -> CIImage {
        image.autoAdjustmentFilters(options: [.redEye: false]).reduce(image) { result, filter in
            filter.setValue(result, forKey: kCIInputImageKey)
            return filter.outputImage ?? result
        }
    }

    /// Redraws the image within the size limit so that its pixels match its orientation, which `cgImage` alone does not carry.
    static func uprightImage(from image: UIImage) -> CGImage? {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longestSide = max(pixelSize.width, pixelSize.height)
        guard longestSide > 0 else {
            return nil
        }
        let ratio = min(1, Constants.maxDimension / longestSide)
        let targetSize = CGSize(width: max(1, (pixelSize.width * ratio).rounded()),
                                height: max(1, (pixelSize.height * ratio).rounded()))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { context in
            let bounds = CGRect(origin: .zero, size: targetSize)
            UIColor.white.setFill()
            context.fill(bounds)
            context.cgContext.interpolationQuality = .high
            image.draw(in: bounds)
        }
        return rendered.cgImage
    }
}
