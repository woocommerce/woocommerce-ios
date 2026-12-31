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

    // MARK: - compose with exposure, contrast and saturation

    @Test func compose_when_exposure_changes_then_the_subject_gets_brighter_or_darker_and_the_background_stays_white() throws {
        // Given
        let cutout = makeCutout(sourceGray: 0.5, enhancedGray: 0.5)

        // When
        let brighter = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(exposure: 1))
        let darker = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(exposure: -1))

        // Then
        #expect(try pixel(of: brighter, at: Points.insideSubject).red > 160)
        #expect(try pixel(of: darker, at: Points.insideSubject).red < 100)
        #expect(try pixel(of: brighter, at: Points.farFromSubject) == Pixel.white)
        #expect(try pixel(of: darker, at: Points.farFromSubject) == Pixel.white)
    }

    @Test(arguments: [-1.0, 1.0])
    func compose_when_contrast_changes_then_the_middle_gray_of_the_subject_stays(contrast: Double) throws {
        // Given
        let cutout = makeCutout(sourceGray: 0.5, enhancedGray: 0.5)

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(contrast: contrast))

        // Then
        #expect((125...130).contains(try pixel(of: output, at: Points.insideSubject).red))
    }

    @Test func compose_when_contrast_goes_up_then_darks_get_darker_and_lights_get_lighter() throws {
        // Given
        let dark = makeCutout(sourceGray: 0.25, enhancedGray: 0.25)
        let light = makeCutout(sourceGray: 0.75, enhancedGray: 0.75)
        let edits = ProductImageEdits(contrast: 1)

        // When
        let darkOutput = ProductImageBackgroundRemover.compose(dark, edits: edits)
        let lightOutput = ProductImageBackgroundRemover.compose(light, edits: edits)

        // Then
        #expect(try pixel(of: darkOutput, at: Points.insideSubject).red < 54)
        #expect(try pixel(of: lightOutput, at: Points.insideSubject).red > 201)
    }

    @Test func compose_when_contrast_goes_down_then_darks_and_lights_get_closer_to_the_middle_gray() throws {
        // Given
        let dark = makeCutout(sourceGray: 0.25, enhancedGray: 0.25)
        let light = makeCutout(sourceGray: 0.75, enhancedGray: 0.75)
        let edits = ProductImageEdits(contrast: -1)

        // When
        let darkOutput = ProductImageBackgroundRemover.compose(dark, edits: edits)
        let lightOutput = ProductImageBackgroundRemover.compose(light, edits: edits)

        // Then
        #expect((74...127).contains(try pixel(of: darkOutput, at: Points.insideSubject).red))
        #expect((128...181).contains(try pixel(of: lightOutput, at: Points.insideSubject).red))
    }

    @Test func compose_when_saturation_is_at_its_lowest_then_the_subject_is_gray() throws {
        // Given
        let cutout = makeCutout(sourceColor: CIColor(red: 0.8, green: 0.4, blue: 0.2))

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(saturation: -1))

        // Then
        let subject = try pixel(of: output, at: Points.insideSubject)
        #expect(abs(Int(subject.red) - Int(subject.green)) <= 1)
        #expect(abs(Int(subject.green) - Int(subject.blue)) <= 1)
    }

    @Test func compose_when_saturation_goes_up_then_the_colors_of_the_subject_are_further_apart() throws {
        // Given
        let cutout = makeCutout(sourceColor: CIColor(red: 0.6, green: 0.5, blue: 0.4))

        // When
        let plain = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits())
        let vivid = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(saturation: 1))

        // Then
        let plainSubject = try pixel(of: plain, at: Points.insideSubject)
        let vividSubject = try pixel(of: vivid, at: Points.insideSubject)
        #expect(vividSubject.red > plainSubject.red)
        #expect(vividSubject.blue < plainSubject.blue)
    }

    @Test func compose_when_exposure_contrast_and_saturation_are_at_0_then_the_subject_does_not_change() throws {
        // Given
        let cutout = makeCutout(sourceColor: CIColor(red: 0.6, green: 0.5, blue: 0.4))

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(exposure: 0, contrast: 0, saturation: 0))

        // Then
        let actual = try pixel(of: output, at: Points.insideSubject)
        let expected = try pixel(of: cutout.source, at: Points.insideSubject)
        // Compositing can round sRGB channels differently from rendering the source directly.
        #expect(actual.isClose(to: expected))
    }

    @Test func compose_when_enhance_and_exposure_are_both_on_then_the_exposure_applies_to_the_enhanced_subject() throws {
        // Given
        let cutout = makeCutout(sourceGray: 0.3, enhancedGray: 0.5)

        // When
        let enhanced = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 1))
        let brighter = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(enhanceAmount: 1, exposure: 1))

        // Then
        #expect((126...130).contains(try pixel(of: enhanced, at: Points.insideSubject).red))
        #expect(try pixel(of: brighter, at: Points.insideSubject).red > 160)
    }

    // MARK: - backgrounds

    @Test func compose_when_the_background_is_a_color_then_the_subject_is_kept_over_that_color() throws {
        // Given
        let cutout = makeCutout()

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(background: .color(.charcoal)))

        // Then
        #expect(output.extent == extent)
        #expect(try pixel(of: output, at: Points.insideSubject) == Pixel(red: 255, green: 0, blue: 0))
        let background = try pixel(of: output, at: Points.farFromSubject)
        #expect((37...39).contains(background.red))
        #expect((37...39).contains(background.green))
        #expect((42...44).contains(background.blue))
    }

    @Test func compose_when_shadow_is_on_over_a_color_then_the_color_is_darker_below_the_subject_only() throws {
        // Given
        let cutout = makeCutout()
        let background = ProductImageBackground.color(.sky)

        // When
        let plain = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(background: background))
        let shadowed = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(background: background, shadowOpacity: 0.8))

        // Then
        #expect(try pixel(of: shadowed, at: Points.belowSubject).blue < pixel(of: plain, at: Points.belowSubject).blue - 10)
        #expect(try pixel(of: shadowed, at: Points.farFromSubject) == pixel(of: plain, at: Points.farFromSubject))
    }

    @Test(arguments: ProductImageBackground.presets)
    func image_when_the_background_is_a_preset_then_it_covers_the_extent_with_opaque_pixels(background: ProductImageBackground) throws {
        // Given
        let extent = CGRect(x: 20, y: 10, width: 300, height: 200)

        // When
        let image = background.image(covering: extent)

        // Then
        #expect(image.extent == extent)
        for point in [CGPoint(x: 20, y: 10), CGPoint(x: 319, y: 209), CGPoint(x: 20, y: 209), CGPoint(x: 319, y: 10), CGPoint(x: 170, y: 110)] {
            #expect(try alpha(of: image, at: point) == 255)
        }
    }

    @Test func image_when_the_background_is_stripes_then_the_colors_alternate_at_a_fraction_of_the_extent() throws {
        // Given
        let stripeWidth = extent.width / 16

        // When
        let image = ProductImageBackground.pattern(.stripes).image(covering: extent)

        // Then
        let first = try pixel(of: image, at: CGPoint(x: extent.midX + stripeWidth * 0.5, y: 100))
        let second = try pixel(of: image, at: CGPoint(x: extent.midX + stripeWidth * 1.5, y: 100))
        let third = try pixel(of: image, at: CGPoint(x: extent.midX + stripeWidth * 2.5, y: 100))
        #expect(first != second)
        #expect(first == third)
    }

    @Test func image_when_the_background_is_dots_then_the_pattern_repeats_at_a_fraction_of_the_extent() throws {
        // Given
        let spacing = extent.width / 12

        // When
        let image = ProductImageBackground.pattern(.dots).image(covering: extent)

        // Then
        let dot = try pixel(of: image, at: CGPoint(x: spacing * 0.5, y: spacing * 0.5))
        let nextDot = try pixel(of: image, at: CGPoint(x: spacing * 5.5, y: spacing * 3.5))
        let betweenDots = try pixel(of: image, at: CGPoint(x: spacing * 5, y: spacing * 3))
        #expect(dot == nextDot)
        #expect(dot != betweenDots)
    }

    @Test func image_when_the_photo_is_wider_than_the_extent_then_its_middle_fills_the_extent() throws {
        // Given
        let photo = makePhoto(size: CGSize(width: 400, height: 200),
                              areas: [(CGRect(x: 100, y: 0, width: 100, height: 200), .red), (CGRect(x: 200, y: 0, width: 100, height: 200), .blue)])

        // When
        let image = ProductImageBackground.photo(photo).image(covering: extent)

        // Then
        #expect(image.extent == extent)
        #expect(try pixel(of: image, at: CGPoint(x: 2, y: 100)) == Pixel(red: 255, green: 0, blue: 0))
        #expect(try pixel(of: image, at: CGPoint(x: 197, y: 100)) == Pixel(red: 0, green: 0, blue: 255))
    }

    @Test func image_when_the_photo_is_smaller_and_taller_than_the_extent_then_it_is_scaled_up_to_fill_the_extent() throws {
        // Given
        let photo = makePhoto(size: CGSize(width: 50, height: 100),
                              areas: [(CGRect(x: 0, y: 0, width: 50, height: 50), .blue), (CGRect(x: 0, y: 50, width: 50, height: 50), .red)])

        // When
        let image = ProductImageBackground.photo(photo).image(covering: extent)

        // Then
        #expect(try pixel(of: image, at: CGPoint(x: 100, y: 10)) == Pixel(red: 0, green: 0, blue: 255))
        #expect(try pixel(of: image, at: CGPoint(x: 100, y: 190)) == Pixel(red: 255, green: 0, blue: 0))
        for point in [CGPoint.zero, CGPoint(x: 199, y: 199), CGPoint(x: 0, y: 199), CGPoint(x: 199, y: 0)] {
            #expect(try alpha(of: image, at: point) == 255)
        }
    }

    @Test func compose_when_the_background_is_a_photo_then_the_subject_is_kept_over_the_photo() throws {
        // Given
        let cutout = makeCutout()
        let photo = makePhoto(size: CGSize(width: 100, height: 100), areas: [(CGRect(x: 0, y: 0, width: 100, height: 100), .green)])

        // When
        let output = ProductImageBackgroundRemover.compose(cutout, edits: ProductImageEdits(background: .photo(photo)))

        // Then
        #expect(try pixel(of: output, at: Points.insideSubject) == Pixel(red: 255, green: 0, blue: 0))
        #expect(try pixel(of: output, at: Points.farFromSubject) == Pixel(red: 0, green: 255, blue: 0))
    }

    @Test func prepareBackground_when_the_image_is_rotated_then_the_photo_is_upright() async throws {
        // Given
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20), format: .init(for: .init(displayScale: 1))).image { context in
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        let rotated = UIImage(cgImage: try #require(landscape.cgImage), scale: 1, orientation: .right)

        // When
        let photo = try await ProductImageBackgroundRemover().prepareBackground(rotated)

        // Then
        #expect(photo.image.extent.size == CGSize(width: 20, height: 40))
    }

    @Test func thumbnail_when_the_background_is_a_preset_then_it_is_a_square_image() async throws {
        // When
        let thumbnail = try await ProductImageBackgroundRemover().thumbnail(of: .pattern(.checkerboard))

        // Then
        let cgImage = try #require(thumbnail.cgImage)
        #expect(cgImage.width == cgImage.height)
        #expect(cgImage.width > 0)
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

    /// A cutout whose enhanced version is the same as its source.
    func makeCutout(sourceColor: CIColor) -> ProductImageCutout {
        let source = CIImage(color: sourceColor).cropped(to: extent)
        return ProductImageCutout(source: source, enhancedSource: source, mask: makeMask(), subjectBounds: subject)
    }

    func makeCutout(sourceGray: CGFloat, enhancedGray: CGFloat) -> ProductImageCutout {
        ProductImageCutout(source: CIImage(color: CIColor(red: sourceGray, green: sourceGray, blue: sourceGray)).cropped(to: extent),
                           enhancedSource: CIImage(color: CIColor(red: enhancedGray, green: enhancedGray, blue: enhancedGray)).cropped(to: extent),
                           mask: makeMask(),
                           subjectBounds: subject)
    }

    /// A black photo with the given areas in other colors, in Core Image coordinates.
    func makePhoto(size: CGSize, areas: [(CGRect, CIColor)]) -> ProductImageBackgroundPhoto {
        let black = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        let image = areas.reduce(black) { result, area in
            CIImage(color: area.1).cropped(to: area.0).composited(over: result)
        }
        return ProductImageBackgroundPhoto(image: image)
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
        let bytes = try bytes(of: image, at: point)
        return Pixel(red: bytes[0], green: bytes[1], blue: bytes[2])
    }

    func alpha(of image: CIImage, at point: CGPoint) throws -> UInt8 {
        try bytes(of: image, at: point)[3]
    }

    func bytes(of image: CIImage, at point: CGPoint) throws -> [UInt8] {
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
        return bytes
    }
}
