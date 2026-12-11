import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

protocol ProductImageBackgroundRemoverProtocol: Sendable {
    /// Returns an opaque copy of the image where everything except the detected subjects is white.
    func removeBackground(from image: UIImage) async throws -> UIImage
}

enum ProductImageBackgroundRemoverError: Error {
    case noSubjectDetected
    case processingFailed
}

/// Removes the background of an image on device with Vision's foreground instance mask.
final class ProductImageBackgroundRemover: ProductImageBackgroundRemoverProtocol {
    func removeBackground(from image: UIImage) async throws -> UIImage {
        try await Task.detached(priority: .userInitiated) {
            try Self.process(image)
        }.value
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

private extension ProductImageBackgroundRemover {
    enum Constants {
        /// Bounds memory use, and matches the limit on Android. The mask Vision produces is 512 px whatever the input size.
        static let maxDimension: CGFloat = 2048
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

    static func process(_ image: UIImage) throws -> UIImage {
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

        let inputImage = CIImage(cgImage: input)
        // The mask's values are how much of each pixel is subject. Read as colors they would be darkened, thinning the edge.
        let mask = CIImage(cvPixelBuffer: maskBuffer, options: [.colorSpace: NSNull()])
        let filter = CIFilter.blendWithMask()
        filter.inputImage = cleaningEdge(of: inputImage, mask: mask)
        filter.maskImage = trimmingEdge(of: mask)
        filter.backgroundImage = CIImage(color: .white).cropped(to: inputImage.extent)

        guard let outputImage = filter.outputImage,
              let output = CIContext(options: [.workingFormat: CIFormat.RGBAh]).createCGImage(outputImage, from: inputImage.extent) else {
            throw ProductImageBackgroundRemoverError.processingFailed
        }
        return UIImage(cgImage: output)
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
