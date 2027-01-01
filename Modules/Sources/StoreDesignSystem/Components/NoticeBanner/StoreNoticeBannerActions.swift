import SwiftUI

struct StoreNoticeBannerActions: View {
    let actionTitle: String?
    let action: (() -> Void)?
    let prominentActionTitle: String?
    let prominentAction: (() -> Void)?
    let tone: StoreNoticeBannerTone

    var body: some View {
        if let actionTitle, let action {
            if let prominentActionTitle, let prominentAction {
                // Stacks only when the single-line titles don't fit side by side, so no title breaks mid-word.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: StoreSpacing.s3) {
                        StoreNoticeBannerActionButton(actionTitle,
                                                      isProminent: false,
                                                      tone: tone,
                                                      action: action)
                        StoreNoticeBannerActionButton(prominentActionTitle,
                                                      isProminent: true,
                                                      tone: tone,
                                                      action: prominentAction)
                    }
                    VStack(spacing: StoreSpacing.s3) {
                        StoreNoticeBannerActionButton(prominentActionTitle,
                                                      isProminent: true,
                                                      isFullWidth: true,
                                                      tone: tone,
                                                      action: prominentAction)
                        StoreNoticeBannerActionButton(actionTitle,
                                                      isProminent: false,
                                                      isFullWidth: true,
                                                      tone: tone,
                                                      action: action)
                    }
                }
            } else {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .storeTextStyle(.bodyMedium.emphasized)
                    .underline()
            }
        }
    }
}
