import PhotosUI
import StoreDesignSystem
import SwiftUI

final class ProductImageEditorHostingController: UIHostingController<ProductImageEditorView> {
    init(viewModel: ProductImageEditorViewModel) {
        super.init(rootView: ProductImageEditorView(viewModel: viewModel))
    }

    dynamic required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct ProductImageEditorView: View {
    @Bindable var viewModel: ProductImageEditorViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isPhotoPickerPresented = false
    @State private var pickedPhoto: PhotosPickerItem?

    var body: some View {
        VStack(spacing: StoreSpacing.s0) {
            imageArea
            editControls
        }
        .background(Color.storeSurface)
        .navigationTitle(Localization.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(Localization.cancel) {
                    viewModel.cancelTapped()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(viewModel.saveButtonTitle) {
                    viewModel.saveTapped()
                }
                .disabled(viewModel.isSaveEnabled == false)
            }
        }
        .alert(Localization.Discard.title, isPresented: $viewModel.isDiscardConfirmationPresented) {
            Button(Localization.Discard.confirm, role: .destructive) {
                viewModel.discard()
            }
            Button(Localization.Discard.keepEditing, role: .cancel) {}
        } message: {
            Text(Localization.Discard.message)
        }
        .alert(Localization.Background.photoFailed, isPresented: $viewModel.isBackgroundPhotoErrorPresented) {
            Button(Localization.Background.dismissError, role: .cancel) {}
        }
        .photosPicker(isPresented: $isPhotoPickerPresented, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, photo in
            guard let photo else {
                return
            }
            // Cleared so that picking the same photo again counts as a change.
            pickedPhoto = nil
            Task {
                await viewModel.backgroundPhotoPicked {
                    try await photo.loadTransferable(type: Data.self)
                }
            }
        }
        .task {
            await viewModel.removeBackground()
        }
        .task {
            await viewModel.loadBackgroundThumbnails()
        }
    }
}

private extension ProductImageEditorView {
    var imageArea: some View {
        ZStack {
            if let image = viewModel.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityHidden(true)
            }
            if viewModel.isInProgress {
                progressIndicator
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var editControls: some View {
        VStack(spacing: StoreSpacing.s0) {
            if let tool = viewModel.selectedTool {
                controls(for: tool)
                    .id(tool)
                    .transition(.opacity)
            }
            StoreDivider()
            toolbar
                .padding(.vertical, StorePadding.p3)
        }
        .background(Color.storeSurfaceBright)
        .animation(reduceMotion ? nil : .easeOut(duration: StoreMotion.selectionDuration), value: viewModel.selectedTool)
        .disabled(viewModel.areEditsEnabled == false)
    }

    /// The tools scroll sideways. Where the width is compact, a tool is cut off at the edge whatever that width is,
    /// which tells that there are more of them.
    var toolbar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: StoreSpacing.s0) {
                    ForEach(ProductImageEditorTool.allCases, id: \.self) { tool in
                        toolButton(tool)
                            .containerRelativeFrame(.horizontal) { width, _ in
                                toolWidth(in: width)
                            }
                    }
                }
            }
            .scrollIndicators(.hidden)
            // Centers the tools where they all fit.
            .defaultScrollAnchor(.center, for: .alignment)
            // Keeps the tool that was tapped away from the edge, which brings the tools next to it into view.
            .onChange(of: viewModel.selectedTool) { _, tool in
                guard let tool else {
                    return
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: StoreMotion.selectionDuration)) {
                    proxy.scrollTo(tool, anchor: .center)
                }
            }
        }
    }

    func toolWidth(in width: CGFloat) -> CGFloat {
        let hasLargeText = dynamicTypeSize.isAccessibilitySize
        if horizontalSizeClass == .regular, hasLargeText == false {
            return Layout.regularToolWidth
        }
        return width / (hasLargeText ? Layout.visibleToolsWithLargeText : Layout.visibleTools)
    }

    @ViewBuilder
    func controls(for tool: ProductImageEditorTool) -> some View {
        if let adjustment = tool.adjustment {
            slider(for: tool, adjustment: adjustment)
        } else {
            backgroundPicker
        }
    }

    func slider(for tool: ProductImageEditorTool, adjustment: ProductImageEditorAdjustment) -> some View {
        let amount = Binding {
            viewModel.edits[keyPath: adjustment.amount]
        } set: { amount in
            viewModel.setAmount(amount, of: tool)
        }
        let amountText = viewModel.amountText(of: tool)
        return HStack(spacing: StoreSpacing.s3) {
            Slider(value: amount, in: adjustment.range)
                .tint(Color.storePrimary)
                .accessibilityLabel(controlsLabel(for: tool))
                // The default value is the position along the slider, which is 50% where a tool that goes both ways is off.
                .accessibilityValue(amountText ?? amount.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
            if let amountText {
                Text(amountText)
                    .storeTextStyle(.labelMedium)
                    .monospacedDigit()
                    .foregroundStyle(Color.storeOnSurfaceVariant)
                    .frame(minWidth: Layout.amountTextMinWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, StorePadding.p5)
        .padding(.vertical, StorePadding.p3)
    }

    var backgroundPicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: StoreSpacing.s2) {
                photoButton
                    .padding(StorePadding.p2)
                ForEach(viewModel.backgrounds, id: \.self) { background in
                    backgroundButton(background)
                }
            }
            .padding(.horizontal, StorePadding.p4)
            .padding(.vertical, StorePadding.p2)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(controlsLabel(for: .background))
    }

    var photoButton: some View {
        Button {
            isPhotoPickerPresented = true
        } label: {
            ZStack {
                if viewModel.isLoadingBackgroundPhoto {
                    ProgressView()
                } else {
                    StoreIcon.Plus.regular.image(size: .large)
                }
            }
            .foregroundStyle(Color.storeOnSurfaceVariant)
            .frame(width: StoreSize.minimumTapTarget, height: StoreSize.minimumTapTarget)
            .overlay(Circle().strokeBorder(Color.storeOutline, lineWidth: StoreStrokeWidth.regular))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isLoadingBackgroundPhoto)
        .accessibilityLabel(Localization.Background.choosePhoto)
    }

    /// The ring marks the background that is applied.
    func backgroundButton(_ background: ProductImageBackground) -> some View {
        let isSelected = viewModel.edits.background == background
        return Button {
            viewModel.edits.background = background
        } label: {
            backgroundSwatch(background)
                .frame(width: StoreSize.minimumTapTarget, height: StoreSize.minimumTapTarget)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.storeOutlineVariant, lineWidth: StoreStrokeWidth.regular))
                .padding(StorePadding.p2)
                .overlay(Circle().strokeBorder(isSelected ? Color.storePrimary : Color.clear, lineWidth: StoreStrokeWidth.mediumIncreased))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(for: background))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    func backgroundSwatch(_ background: ProductImageBackground) -> some View {
        if let thumbnail = viewModel.backgroundThumbnails[background] {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
        } else {
            Color.storeSurfaceDim
        }
    }

    /// The capsule marks the tool whose slider is shown, and the filled icon the tools that are on.
    func toolButton(_ tool: ProductImageEditorTool) -> some View {
        let isSelected = viewModel.selectedTool == tool
        let isOn = viewModel.isOn(tool)
        return Button {
            viewModel.toolTapped(tool)
        } label: {
            VStack(spacing: StoreSpacing.s2) {
                icon(for: tool, isOn: isOn)
                    .accessibilityHidden(true)
                    .frame(width: StoreSize.tabRowHeight, height: StoreSize.minimumTapTarget)
                    .background(isSelected ? Color.storePrimaryContainer : Color.clear, in: Capsule())
                Text(title(for: tool))
                    .storeTextStyle(.labelSmall)
            }
            .foregroundStyle(isSelected ? Color.storeOnPrimaryContainer : isOn ? Color.storePrimary : Color.storeOnSurfaceVariant)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? Localization.toolOn : Localization.toolOff)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    func icon(for tool: ProductImageEditorTool, isOn: Bool) -> some View {
        switch tool {
        case .background:
            (isOn ? StoreIcon.Grid.solid : StoreIcon.Grid.regular).image(size: .largeIncreased)
        case .enhance:
            // A wand tells the tool apart from the sparkles that open this screen.
            symbol("wand.and.stars", isOn: isOn)
        case .exposure:
            symbol("plusminus.circle", isOn: isOn)
        case .contrast:
            symbol("circle.lefthalf.filled", isOn: isOn)
        case .saturation:
            symbol("drop", isOn: isOn)
        case .shadow:
            (isOn ? StoreIcon.LayerGroup.solid : StoreIcon.LayerGroup.regular).image(size: .largeIncreased)
        }
    }

    /// For the tools that the design system has no icon for. Not every symbol has a filled variant, so its weight
    /// also tells when the tool is on.
    func symbol(_ name: String, isOn: Bool) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .symbolVariant(isOn ? .fill : .none)
            .fontWeight(isOn ? .bold : .regular)
            .frame(width: Layout.symbolSize, height: Layout.symbolSize)
    }

    func title(for tool: ProductImageEditorTool) -> String {
        switch tool {
        case .background:
            Localization.Background.title
        case .enhance:
            Localization.enhance
        case .exposure:
            Localization.exposure
        case .contrast:
            Localization.contrast
        case .saturation:
            Localization.saturation
        case .shadow:
            Localization.shadow
        }
    }

    func controlsLabel(for tool: ProductImageEditorTool) -> String {
        switch tool {
        case .background:
            Localization.Background.title
        case .enhance:
            Localization.enhanceAmount
        case .exposure, .contrast, .saturation:
            title(for: tool)
        case .shadow:
            Localization.shadowOpacity
        }
    }

    func title(for background: ProductImageBackground) -> String {
        switch background {
        case .color(.white):
            Localization.Background.white
        case .color(.lightGray):
            Localization.Background.lightGray
        case .color(.cream):
            Localization.Background.cream
        case .color(.blush):
            Localization.Background.blush
        case .color(.sky):
            Localization.Background.sky
        case .color(.sage):
            Localization.Background.sage
        case .color(.charcoal):
            Localization.Background.charcoal
        case .pattern(.spotlight):
            Localization.Background.spotlight
        case .pattern(.sunrise):
            Localization.Background.sunrise
        case .pattern(.stripes):
            Localization.Background.stripes
        case .pattern(.checkerboard):
            Localization.Background.checkerboard
        case .pattern(.dots):
            Localization.Background.dots
        case .photo:
            Localization.Background.photo
        }
    }

    var progressIndicator: some View {
        VStack(spacing: StoreSpacing.s3) {
            ProgressView()
                .tint(Color.storeOnInverseSurface)
            Text(Localization.removingBackground)
                .storeTextStyle(.labelMedium)
                .foregroundStyle(Color.storeOnInverseSurface)
        }
        .padding(StorePadding.p5)
        .background(Color.storeInverseSurface, in: RoundedRectangle(cornerRadius: StoreRadius.medium))
        .accessibilityElement(children: .combine)
    }

    enum Layout {
        /// Matches `StoreIconSize.largeIncreased`.
        static let symbolSize: CGFloat = 24
        /// The width of a tool where the width is regular, which has room for all the tools.
        static let regularToolWidth = StoreSize.tabRowHeight + StoreSpacing.s8
        /// How many tools are in view at a time where the width is compact. The half is the tool cut off at the edge.
        static let visibleTools: CGFloat = 4.5
        static let visibleToolsWithLargeText: CGFloat = 2.5
        /// Fits "+100", so that the slider keeps its length while the amount changes.
        static let amountTextMinWidth: CGFloat = 40
    }

    enum Localization {
        static let title = NSLocalizedString(
            "productImageEditor.title",
            value: "Edit photo",
            comment: "Title of the screen to edit a product image."
        )
        static let cancel = NSLocalizedString(
            "productImageEditor.cancel",
            value: "Cancel",
            comment: "Button to leave the product image editor without saving."
        )
        static let removingBackground = NSLocalizedString(
            "productImageEditor.removingBackground",
            value: "Removing background…",
            comment: "Progress message shown over a product image while its background is being removed."
        )
        static let enhance = NSLocalizedString(
            "productImageEditor.tool.enhance",
            value: "Enhance",
            comment: "Title of the button that shows the slider for improving the lighting and colors of a product image in the product image editor."
        )
        static let exposure = NSLocalizedString(
            "productImageEditor.tool.exposure",
            value: "Exposure",
            comment: "Title of the button that shows the slider for making the subject of a product image brighter or darker " +
            "in the product image editor. Also the accessibility label of that slider."
        )
        static let contrast = NSLocalizedString(
            "productImageEditor.tool.contrast",
            value: "Contrast",
            comment: "Title of the button that shows the slider for the contrast of the subject of a product image " +
            "in the product image editor. Also the accessibility label of that slider."
        )
        static let saturation = NSLocalizedString(
            "productImageEditor.tool.saturation",
            value: "Saturation",
            comment: "Title of the button that shows the slider for how vivid the colors of the subject of a product image are " +
            "in the product image editor. Also the accessibility label of that slider."
        )
        static let shadow = NSLocalizedString(
            "productImageEditor.tool.shadow",
            value: "Shadow",
            comment: "Title of the button that shows the slider for the shadow under the subject of a product image in the product image editor."
        )
        static let enhanceAmount = NSLocalizedString(
            "productImageEditor.enhanceAmount.accessibilityLabel",
            value: "Enhance intensity",
            comment: "Accessibility label of the slider that sets how strongly the lighting and colors " +
            "of a product image are improved in the product image editor."
        )
        static let toolOn = NSLocalizedString(
            "productImageEditor.tool.on",
            value: "On",
            comment: "Accessibility value of a tool in the product image editor whose effect is applied to the image."
        )
        static let toolOff = NSLocalizedString(
            "productImageEditor.tool.off",
            value: "Off",
            comment: "Accessibility value of a tool in the product image editor whose effect is not applied to the image."
        )
        static let shadowOpacity = NSLocalizedString(
            "productImageEditor.shadowOpacity.accessibilityLabel",
            value: "Shadow opacity",
            comment: "Accessibility label of the slider that sets how dark the shadow is in the product image editor."
        )

        enum Background {
            static let title = NSLocalizedString(
                "productImageEditor.tool.background",
                value: "Background",
                comment: "Title of the button that shows the backgrounds to put behind the subject of a product image in the product image editor."
            )
            static let choosePhoto = NSLocalizedString(
                "productImageEditor.background.choosePhoto",
                value: "Choose a photo",
                comment: "Accessibility label of the button to pick a photo to use as the background of a product image in the product image editor."
            )
            static let photoFailed = NSLocalizedString(
                "productImageEditor.background.photoFailed",
                value: "Couldn't use this photo. Please try a different one.",
                comment: "Title of the alert shown when a photo cannot be used as the background of a product image in the product image editor."
            )
            static let dismissError = NSLocalizedString(
                "productImageEditor.background.dismissError",
                value: "OK",
                comment: "Button to dismiss the alert shown when a photo cannot be used as the background of a product image."
            )
            static let photo = NSLocalizedString(
                "productImageEditor.background.photo",
                value: "Photo",
                comment: "Accessibility label of a background of a product image in the product image editor that is a photo picked by the merchant."
            )
            static let white = NSLocalizedString(
                "productImageEditor.background.white",
                value: "White",
                comment: "Accessibility label of the white background of a product image in the product image editor."
            )
            static let lightGray = NSLocalizedString(
                "productImageEditor.background.lightGray",
                value: "Light gray",
                comment: "Accessibility label of the light gray background of a product image in the product image editor."
            )
            static let cream = NSLocalizedString(
                "productImageEditor.background.cream",
                value: "Cream",
                comment: "Accessibility label of the cream colored background of a product image in the product image editor."
            )
            static let blush = NSLocalizedString(
                "productImageEditor.background.blush",
                value: "Pink",
                comment: "Accessibility label of the light pink background of a product image in the product image editor."
            )
            static let sky = NSLocalizedString(
                "productImageEditor.background.sky",
                value: "Light blue",
                comment: "Accessibility label of the light blue background of a product image in the product image editor."
            )
            static let sage = NSLocalizedString(
                "productImageEditor.background.sage",
                value: "Light green",
                comment: "Accessibility label of the light green background of a product image in the product image editor."
            )
            static let charcoal = NSLocalizedString(
                "productImageEditor.background.charcoal",
                value: "Dark gray",
                comment: "Accessibility label of the dark gray background of a product image in the product image editor."
            )
            static let spotlight = NSLocalizedString(
                "productImageEditor.background.spotlight",
                value: "Spotlight",
                comment: "Accessibility label of a background of a product image in the product image editor. " +
                "It is white in the middle and gray towards the edges, like a backdrop lit by a spotlight."
            )
            static let sunrise = NSLocalizedString(
                "productImageEditor.background.sunrise",
                value: "Warm gradient",
                comment: "Accessibility label of a background of a product image in the product image editor. It fades from light yellow to pink."
            )
            static let stripes = NSLocalizedString(
                "productImageEditor.background.stripes",
                value: "Stripes",
                comment: "Accessibility label of the striped background of a product image in the product image editor."
            )
            static let checkerboard = NSLocalizedString(
                "productImageEditor.background.checkerboard",
                value: "Checkerboard",
                comment: "Accessibility label of the checkered background of a product image in the product image editor."
            )
            static let dots = NSLocalizedString(
                "productImageEditor.background.dots",
                value: "Dots",
                comment: "Accessibility label of the dotted background of a product image in the product image editor."
            )
        }

        enum Discard {
            static let title = NSLocalizedString(
                "productImageEditor.discard.title",
                value: "Discard image?",
                comment: "Title of the alert shown when leaving the product image editor without saving the result."
            )
            static let message = NSLocalizedString(
                "productImageEditor.discard.message",
                value: "The image with the background removed won't be saved.",
                comment: "Message of the alert shown when leaving the product image editor without saving the result."
            )
            static let confirm = NSLocalizedString(
                "productImageEditor.discard.confirm",
                value: "Discard",
                comment: "Button on the alert to leave the product image editor without saving the result."
            )
            static let keepEditing = NSLocalizedString(
                "productImageEditor.discard.keepEditing",
                value: "Keep editing",
                comment: "Button on the alert to stay on the product image editor."
            )
        }
    }
}
