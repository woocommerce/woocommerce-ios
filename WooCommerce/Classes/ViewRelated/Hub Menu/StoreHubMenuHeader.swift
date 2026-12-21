import Kingfisher
import StoreDesignSystem
import SwiftUI

/// Store identity and store-switching control displayed at the top of the More tab.
struct StoreHubMenuHeader: View {
    let storeTitle: String
    let planName: String
    let storeURL: URL
    let avatarURL: URL?
    let switchStoreEnabled: Bool
    let onSwitchStore: () -> Void

    var body: some View {
        Group {
            if switchStoreEnabled {
                Button(action: onSwitchStore) {
                    content
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("switch-store-button")
            } else {
                content
                    .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.storeSurfaceBright)
        .clipShape(RoundedRectangle(cornerRadius: StoreRadius.extraLarge))
    }

    private var content: some View {
        ViewThatFits(in: .horizontal) {
            horizontalHeader(inlineStoreDetails)
            horizontalHeader(stackedStoreDetails)
            verticalHeader(stackedStoreDetails)
        }
        .padding(StorePadding.p7)
        .contentShape(Rectangle())
    }

    private func horizontalHeader<Details: View>(_ details: Details) -> some View {
        HStack(spacing: StoreSpacing.s4) {
            avatar
            details
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
            switchStoreIndicator
        }
    }

    private func verticalHeader<Details: View>(_ details: Details) -> some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s4) {
            HStack {
                avatar
                Spacer(minLength: 0)
                switchStoreIndicator
            }
            details
        }
    }

    private var inlineStoreDetails: some View {
        storeDetails {
            HStack(alignment: .firstTextBaseline, spacing: StoreSpacing.s2) {
                storeName
                planBadge
            }
        }
    }

    private var stackedStoreDetails: some View {
        storeDetails {
            storeName
            planBadge
        }
    }

    private func storeDetails<Heading: View>(@ViewBuilder heading: () -> Heading) -> some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s1) {
            heading()

            Text(storeURL.host ?? storeURL.absoluteString)
                .storeTextStyle(.bodySmall)
                .foregroundStyle(.storeOnSurfaceVariant)
                .accessibilityIdentifier("store-url")
        }
    }

    private var storeName: some View {
        Text(storeTitle)
            .storeTextStyle(.titleLarge.emphasized)
            .foregroundStyle(.storeOnSurface)
            .accessibilityIdentifier("store-title")
    }

    @ViewBuilder
    private var planBadge: some View {
        if planName.isNotEmpty {
            StoreBadge(planName)
        }
    }

    @ViewBuilder
    private var switchStoreIndicator: some View {
        if switchStoreEnabled {
            StoreIcon.AngleDown.regular.image(size: .medium)
                .foregroundStyle(.storeOnSurface)
                .accessibilityHidden(true)
        }
    }

    private var avatar: some View {
        KFImage(avatarURL)
            .placeholder { Image(uiImage: .gravatarPlaceholderImage).resizable() }
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: StoreSize.iconContainerSize, height: StoreSize.iconContainerSize)
            .clipShape(RoundedRectangle(cornerRadius: StoreRadius.medium))
            .accessibilityHidden(true)
    }
}
