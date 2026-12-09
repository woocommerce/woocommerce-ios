import CoreImage
import Testing
import UIKit
@testable import WooCommerce

struct ProductImageBackgroundRemoverTests {
    private let context = CIContext(options: [.workingFormat: CIFormat.RGBAh])
    private let extent = CGRect(x: 0, y: 0, width: 200, height: 200)
    /// Not centered vertically, so that a flipped y axis shows.
    private let subject = CGRect(x: 50, y: 20, width: 100, height: 100)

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

    // MARK: - subjectBounds

    @Test func subjectBounds_when_the_mask_has_a_white_area_then_it_returns_the_area_in_Core_Image_coordinates() {
        // Given
        let mask = makeMask()

        // When
        let bounds = ProductImageBackgroundRemover.subjectBounds(of: mask, context: context)

        // Then
        #expect(bounds == subject)
    }

    @Test func subjectBounds_when_the_mask_has_no_white_area_then_it_is_empty() {
        // Given
        let mask = CIImage(color: .black).cropped(to: extent)

        // When
        let bounds = ProductImageBackgroundRemover.subjectBounds(of: mask, context: context)

        // Then
        #expect(bounds.isEmpty)
    }

    // MARK: - compose

    @Test func compose_when_no_edit_is_on_then_the_subject_is_kept_over_a_white_background() throws {
        // Given
        let cutout = makeCutout()

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits())

        // Then
        #expect(output.extent == extent)
        #expect(try pixel(of: output, at: Points.insideSubject) == Pixel(red: 255, green: 0, blue: 0))
        #expect(try pixel(of: output, at: Points.belowSubject) == Pixel.white)
        #expect(try pixel(of: output, at: Points.farFromSubject) == Pixel.white)
    }

    @Test func compose_when_shadow_is_on_then_the_background_is_darker_below_the_subject_only() throws {
        // Given
        let cutout = makeCutout()

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(shadowOpacity: 0.8))

        // Then
        let shadow = try pixel(of: output, at: Points.belowSubject)
        #expect(shadow.red < 240)
        #expect(shadow.red == shadow.green && shadow.green == shadow.blue)
        #expect(try pixel(of: output, at: Points.insideSubject) == Pixel(red: 255, green: 0, blue: 0))
        #expect(try pixel(of: output, at: Points.farFromSubject) == Pixel.white)
    }

    @Test func compose_when_shadow_opacity_is_higher_then_the_shadow_is_darker() throws {
        // Given
        let cutout = makeCutout()

        // When
        let light = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(shadowOpacity: 0.2))
        let dark = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(shadowOpacity: 0.8))

        // Then
        #expect(try pixel(of: dark, at: Points.belowSubject).red < pixel(of: light, at: Points.belowSubject).red)
    }

    @Test func compose_when_enhance_is_at_1_then_the_subject_comes_from_the_enhanced_source() throws {
        // Given
        let cutout = makeCutout()

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 1))

        // Then
        #expect(try pixel(of: output, at: Points.insideSubject) == Pixel(red: 0, green: 0, blue: 255))
        #expect(try pixel(of: output, at: Points.farFromSubject) == Pixel.white)
    }

    @Test func compose_when_enhance_is_between_0_and_1_then_the_subject_is_between_the_source_and_the_enhanced_source() throws {
        // Given
        let cutout = makeCutout()

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 0.5))

        // Then
        let subject = try pixel(of: output, at: Points.insideSubject)
        #expect(subject.red > 0 && subject.red < 255)
        #expect(subject.blue > 0 && subject.blue < 255)
        #expect(subject.green == 0)
    }

    /// The grays are mixed in linear light, so the expected values are not the plain sums of the ones below.
    /// They are ranges because renderers round differently: half of 255 comes out as 127 or 128.
    @Test func compose_when_enhance_is_above_1_and_the_enhanced_source_is_brighter_then_the_subject_is_brighter_still() throws {
        // Given
        let cutout = makeCutout(sourceGray: 0.4, enhancedGray: 0.5)

        // When
        let enhanced = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 1))
        let exaggerated = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 2))

        // Then
        #expect((126...130).contains(try pixel(of: enhanced, at: Points.insideSubject).red))
        #expect((146...150).contains(try pixel(of: exaggerated, at: Points.insideSubject).red))
    }

    @Test func compose_when_enhance_is_above_1_and_the_enhanced_source_is_darker_then_the_subject_is_darker_still() throws {
        // Given
        let cutout = makeCutout(sourceGray: 0.5, enhancedGray: 0.4)

        // When
        let enhanced = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 1))
        let exaggerated = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 2))

        // Then
        #expect((100...104).contains(try pixel(of: enhanced, at: Points.insideSubject).red))
        #expect((62...66).contains(try pixel(of: exaggerated, at: Points.insideSubject).red))
    }

    @Test func compose_when_enhance_is_above_1_and_the_enhanced_source_is_the_same_then_the_subject_does_not_change() throws {
        // Given
        let cutout = makeCutout(sourceGray: 0.3, enhancedGray: 0.3)

        // When
        let exaggerated = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 2))

        // Then
        #expect((75...79).contains(try pixel(of: exaggerated, at: Points.insideSubject).red))
    }
}

private extension ProductImageBackgroundRemoverTests {
    struct Pixel: Equatable {
        static let white = Pixel(red: 255, green: 255, blue: 255)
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

    /// In Core Image coordinates, where y points up.
    enum Points {
        static let insideSubject = CGPoint(x: 100, y: 70)
        /// Within the few points under the subject that its shadow covers.
        static let belowSubject = CGPoint(x: 100, y: 18)
        static let farFromSubject = CGPoint(x: 10, y: 190)
    }

    struct PixelError: Error {}

    func makeMask() -> CIImage {
        CIImage(color: .white).cropped(to: subject).composited(over: CIImage(color: .black).cropped(to: extent))
    }

    /// A red source whose enhanced version is blue, to tell which one an output pixel comes from.
    func makeCutout() -> ProductImageCutout {
        ProductImageCutout(source: CIImage(color: .red).cropped(to: extent),
                           enhancedSource: CIImage(color: .blue).cropped(to: extent),
                           mask: makeMask(),
                           subjectBounds: subject)
    }

    func makeCutout(sourceGray: CGFloat, enhancedGray: CGFloat) -> ProductImageCutout {
        ProductImageCutout(source: CIImage(color: CIColor(red: sourceGray, green: sourceGray, blue: sourceGray)).cropped(to: extent),
                           enhancedSource: CIImage(color: CIColor(red: enhancedGray, green: enhancedGray, blue: enhancedGray)).cropped(to: extent),
                           mask: makeMask(),
                           subjectBounds: subject)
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
}
