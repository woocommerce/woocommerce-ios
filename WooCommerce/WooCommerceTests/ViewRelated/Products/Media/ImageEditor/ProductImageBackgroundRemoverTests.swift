import CoreImage
import Testing
import UIKit
@testable import WooCommerce

struct ProductImageBackgroundRemoverTests {
    private let context = CIContext(options: [.workingFormat: CIFormat.RGBAh])

    // MARK: - trimmingEdge

    @Test(arguments: [(0.2, 0), (0.4, 0), (0.675, 128), (0.95, 255), (1.0, 255)])
    func trimmingEdge_when_the_mask_is_soft_then_its_outer_part_is_cut_off_and_its_inner_part_is_solid(maskValue: Double, expected: Int) {
        // Given
        let mask = makeMask(columns: [Double](repeating: maskValue, count: 8))

        // When
        let trimmed = ProductImageBackgroundRemover.trimmingEdge(of: mask)

        // Then
        let value = Int(coverage(of: trimmed, at: CGPoint(x: 4, y: Strip.middleRow)))
        #expect(abs(value - expected) <= 2)
    }

    // MARK: - cleaningEdge

    @Test func cleaningEdge_when_the_edge_of_the_mask_lies_over_the_background_then_the_edge_takes_the_color_of_the_subject() throws {
        // Given
        let source = makeSource()
        #expect(try pixel(of: source, at: Strip.onEdge) == .green)

        // When
        let cleaned = ProductImageBackgroundRemover.cleaningEdge(of: source, mask: makeMask(columns: Strip.coverage))

        // Then
        #expect(try pixel(of: cleaned, at: Strip.onEdge).isClose(to: .blue))
    }

    @Test func cleaningEdge_when_a_pixel_is_inside_the_subject_or_far_from_it_then_it_keeps_its_color() throws {
        // Given
        let source = makeSource()

        // When
        let cleaned = ProductImageBackgroundRemover.cleaningEdge(of: source, mask: makeMask(columns: Strip.coverage))

        // Then
        #expect(try pixel(of: cleaned, at: Strip.insideSubject).isClose(to: .blue))
        #expect(try pixel(of: cleaned, at: Strip.farFromSubject).isClose(to: .green))
    }

    @Test func cleaningEdge_when_a_detail_is_too_thin_to_have_pixels_away_from_its_edge_then_it_keeps_its_color() throws {
        // Given
        let source = makeSource()
        #expect(try pixel(of: source, at: Strip.onThinDetail) == .red)

        // When
        let cleaned = ProductImageBackgroundRemover.cleaningEdge(of: source, mask: makeMask(columns: Strip.coverage))

        // Then
        #expect(try pixel(of: cleaned, at: Strip.onThinDetail).isClose(to: .red))
    }
}

private extension ProductImageBackgroundRemoverTests {
    struct Pixel: Equatable {
        static let red = Pixel(red: 255, green: 0, blue: 0)
        static let green = Pixel(red: 0, green: 255, blue: 0)
        static let blue = Pixel(red: 0, green: 0, blue: 255)

        let red: UInt8
        let green: UInt8
        let blue: UInt8

        /// Allows for the rounding of the steps an image goes through.
        func isClose(to other: Pixel) -> Bool {
            zip([red, green, blue], [other.red, other.green, other.blue]).allSatisfy { abs(Int($0) - Int($1)) <= 3 }
        }
    }

    /// A strip as wide as the largest image, where the sizes the edge is cleaned with are whole pixels.
    /// A blue subject on the left has a mask that fades out over the green background next to it,
    /// and a red detail of 3 px stands alone further right.
    enum Strip {
        static let width = 2048
        static let height = 16
        static let middleRow: CGFloat = 8
        static let subjectWidth = 1000
        static let edgeWidth = 16
        static let thinDetail = 1500..<1503

        static let insideSubject = CGPoint(x: 500, y: middleRow)
        /// Where the mask is about 0.7, so what is there shows.
        static let onEdge = CGPoint(x: 1004, y: middleRow)
        static let onThinDetail = CGPoint(x: 1501, y: middleRow)
        static let farFromSubject = CGPoint(x: 1800, y: middleRow)

        static let coverage: [Double] = (0..<width).map { column in
            if column < subjectWidth || thinDetail.contains(column) {
                return 1
            }
            let distance = Double(column - subjectWidth) + 0.5
            return max(0, 1 - distance / Double(edgeWidth))
        }
    }

    struct PixelError: Error {}

    /// A mask whose columns have the given coverage from 0 to 1. Like the mask from Vision, it is read without color management.
    func makeMask(columns: [Double]) -> CIImage {
        let row = columns.map { UInt8(($0 * 255).rounded()) }
        let data = Data((0..<Strip.height).flatMap { _ in row })
        return CIImage(bitmapData: data,
                       bytesPerRow: columns.count,
                       size: CGSize(width: columns.count, height: Strip.height),
                       format: .L8,
                       colorSpace: nil)
    }

    func makeSource() -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: Strip.width, height: Strip.height)
        let subject = CGRect(x: 0, y: 0, width: Strip.subjectWidth, height: Strip.height)
        let thinDetail = CGRect(x: Strip.thinDetail.lowerBound, y: 0, width: Strip.thinDetail.count, height: Strip.height)
        return CIImage(color: .red).cropped(to: thinDetail)
            .composited(over: CIImage(color: .blue).cropped(to: subject))
            .composited(over: CIImage(color: .green).cropped(to: extent))
    }

    func pixel(of image: CIImage, at point: CGPoint) throws -> Pixel {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw PixelError()
        }
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image,
                       toBitmap: &bytes,
                       rowBytes: 4,
                       bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
                       format: .RGBA8,
                       colorSpace: colorSpace)
        return Pixel(red: bytes[0], green: bytes[1], blue: bytes[2])
    }

    /// The value of a mask from 0 to 255, as it is without color management.
    func coverage(of mask: CIImage, at point: CGPoint) -> UInt8 {
        var bytes = [UInt8](repeating: 0, count: 1)
        context.render(mask,
                       toBitmap: &bytes,
                       rowBytes: 1,
                       bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
                       format: .R8,
                       colorSpace: nil)
        return bytes[0]
    }
}
