//
//  DocumentCard.swift
//  document-scaner
//
//

import SwiftUI
import UIKit

enum DocumentCardLayout {
    static let cardCornerRadius: CGFloat = 18
    static let thumbnailCornerRadius: CGFloat = 10
    static let thumbnailHeight: CGFloat = 210
    static let detailsHeight: CGFloat = 46
    static let totalCardHeight: CGFloat = 292

    /// Two columns on iPhone, more where there is room, and one when the text is very large.
    static func columns(for dynamicTypeSize: DynamicTypeSize, spacing: CGFloat = 16) -> [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), alignment: .top)]
            : [GridItem(.adaptive(minimum: 158), spacing: spacing, alignment: .top)]
    }
}

struct DocumentCard: View {
    let document: ScannedDocument
    var isSelectionMode = false
    var isSelected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DocumentThumbnail(url: document.previewURL)
                .frame(height: DocumentCardLayout.thumbnailHeight)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 7) {
                Text(document.title)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    HStack(spacing: 3) {
                        Image(systemName: "calendar")

                        Text(document.createdAt.formatted(.dateTime.month(.abbreviated).day().year()))
                    }
                    .lineLimit(1)

                    Text("\u{2022}")
                        .accessibilityHidden(true)

                    HStack(spacing: 3) {
                        Image(systemName: "doc")

                        Text("\(document.pageCount) page\(document.pageCount == 1 ? "" : "s")")
                    }
                    .lineLimit(1)
                }
                .font(.caption2)
                .fontWidth(.condensed)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: DocumentCardLayout.detailsHeight, alignment: .topLeading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: DocumentCardLayout.totalCardHeight, alignment: .topLeading)
        .background(
            cardBackground
        )
        .overlay { cardBorder }
        .overlay(alignment: .topTrailing) { selectionBadge }
        .clipShape(RoundedRectangle(cornerRadius: DocumentCardLayout.cardCornerRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: DocumentCardLayout.cardCornerRadius, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: DocumentCardLayout.cardCornerRadius, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DocumentCardLayout.cardCornerRadius, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                }
            }
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: DocumentCardLayout.cardCornerRadius, style: .continuous)
            .strokeBorder(borderColor, lineWidth: isSelected ? 2 : 1)
    }

    @ViewBuilder
    private var selectionBadge: some View {
        if isSelectionMode {
            DocumentSelectionBadge(isSelected: isSelected)
                .padding(18)
                .transition(.opacity)
        }
    }

    private var borderColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.9)
        }

        return isSelectionMode ? Color(uiColor: .separator).opacity(0.3) : Color(uiColor: .separator).opacity(0.22)
    }
}

/// The round mark on a page, readable over light and dark scans.
struct DocumentSelectionBadge: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
            } else {
                Circle().fill(.black.opacity(0.16))
            }
            Circle().strokeBorder(.white, lineWidth: 2)
        }
        .frame(width: 27, height: 27)
        .shadow(color: .black.opacity(0.22), radius: 2, y: 0.5)
        .accessibilityHidden(true)
    }
}

struct DocumentThumbnail: View {
    let url: URL
    var cornerRadius = DocumentCardLayout.thumbnailCornerRadius

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: ThumbnailPhase = .loading

    var body: some View {
        GeometryReader { proxy in
            let cachedImage = ThumbnailPipeline.shared.cachedImage(
                for: url,
                pointSize: proxy.size,
                scale: UIScreen.main.scale
            )

            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(.tertiarySystemFill),
                                Color(.systemFill)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                if let image = phase.image ?? cachedImage {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                        .clipped()
                        .transition(reduceMotion ? .identity : .opacity)
                } else if phase.isUnavailable {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.text.image")
                            .font(.system(size: 38))
                            .foregroundStyle(.secondary)

                        Text("No Preview")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading preview")
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .task(id: ThumbnailRequest(url: url, size: proxy.size)) {
                if let cachedImage = ThumbnailPipeline.shared.cachedImage(
                    for: url,
                    pointSize: proxy.size,
                    scale: UIScreen.main.scale
                ) {
                    phase = .loaded(cachedImage)
                    return
                }

                if phase.image == nil {
                    phase = .loading
                }
                let image = await ThumbnailPipeline.shared.image(
                    for: url,
                    pointSize: proxy.size,
                    scale: UIScreen.main.scale
                )
                guard !Task.isCancelled else { return }
                if reduceMotion {
                    phase = image.map(ThumbnailPhase.loaded) ?? .unavailable
                } else {
                    withAnimation(.easeOut(duration: 0.18)) {
                        phase = image.map(ThumbnailPhase.loaded) ?? .unavailable
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    /// Tap to open, hold to select. The hold has to come first: attached after the tap, it waits for the
    /// tap to give up and fires at about 0.75 seconds, whatever its minimum duration.
    func onDocumentPress(tap: @escaping () -> Void, hold: @escaping () -> Void) -> some View {
        onLongPressGesture(minimumDuration: 0.35, perform: hold)
            .onTapGesture(perform: tap)
    }
}

private enum ThumbnailPhase {
    case loading
    case loaded(UIImage)
    case unavailable

    var image: UIImage? {
        guard case .loaded(let image) = self else { return nil }
        return image
    }

    var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }
}

private struct ThumbnailRequest: Equatable {
    let url: URL
    let width: Int
    let height: Int

    init(url: URL, size: CGSize) {
        self.url = url
        self.width = Int(size.width.rounded())
        self.height = Int(size.height.rounded())
    }
}

#Preview {
    DocumentCard(document: .previewDocument)
        .padding()
}
