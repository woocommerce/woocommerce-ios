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
        .task {
            await viewModel.removeBackground()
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
                slider(for: tool)
                    .id(tool)
                    .transition(.opacity)
            }
            StoreDivider()
            HStack(spacing: StoreSpacing.s8) {
                ForEach(ProductImageEditorTool.allCases, id: \.self) { tool in
                    toolButton(tool)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, StorePadding.p3)
        }
        .background(Color.storeSurfaceBright)
        .animation(reduceMotion ? nil : .easeOut(duration: StoreMotion.selectionDuration), value: viewModel.selectedTool)
        .disabled(viewModel.areEditsEnabled == false)
    }

    func slider(for tool: ProductImageEditorTool) -> some View {
        Slider(value: $viewModel.edits[dynamicMember: tool.amount], in: tool.amountRange)
            .tint(Color.storePrimary)
            .accessibilityLabel(sliderLabel(for: tool))
            .padding(.horizontal, StorePadding.p5)
            .padding(.vertical, StorePadding.p3)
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
        case .enhance:
            // A wand tells the tool apart from the sparkles that open this screen. The design system icons have
            // no wand, and the symbol has no filled variant, so its weight stands in for one.
            Image(systemName: "wand.and.stars")
                .resizable()
                .scaledToFit()
                .fontWeight(isOn ? .bold : .regular)
                .frame(width: Layout.symbolSize, height: Layout.symbolSize)
        case .shadow:
            (isOn ? StoreIcon.LayerGroup.solid : StoreIcon.LayerGroup.regular).image(size: .largeIncreased)
        }
    }

    func title(for tool: ProductImageEditorTool) -> String {
        switch tool {
        case .enhance:
            Localization.enhance
        case .shadow:
            Localization.shadow
        }
    }

    func sliderLabel(for tool: ProductImageEditorTool) -> String {
        switch tool {
        case .enhance:
            Localization.enhanceAmount
        case .shadow:
            Localization.shadowOpacity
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
