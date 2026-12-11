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

    var body: some View {
        VStack(spacing: StoreSpacing.s0) {
            imageArea
            StoreButton(viewModel.saveButtonTitle, size: .medium, isFullWidth: true) {
                viewModel.saveTapped()
            }
            .disabled(viewModel.isSaveEnabled == false)
            .padding(StorePadding.p5)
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
