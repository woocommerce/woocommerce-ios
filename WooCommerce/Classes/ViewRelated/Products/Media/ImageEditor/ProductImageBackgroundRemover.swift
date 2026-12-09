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

private extension ProductImageBackgroundRemover {
    enum Constants {
        /// Bounds memory use, and matches the limit on Android. The mask Vision produces is 512 px whatever the input size.
        static let maxDimension: CGFloat = 2048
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
        let mask = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)

        let inputImage = CIImage(cgImage: input)
        let filter = CIFilter.blendWithMask()
        filter.inputImage = inputImage
        filter.maskImage = CIImage(cvPixelBuffer: mask)
        filter.backgroundImage = CIImage(color: .white).cropped(to: inputImage.extent)

        guard let outputImage = filter.outputImage,
              let output = CIContext().createCGImage(outputImage, from: inputImage.extent) else {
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
