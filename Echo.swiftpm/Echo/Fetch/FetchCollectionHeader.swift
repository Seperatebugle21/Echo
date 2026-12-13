import SwiftUI

// ============================================================
// MARK: - Album and playlist header
// ============================================================
//
// One header for every album, playlist and artist Fetch shows: the cover,
// what it is, and the ways to bring it into Echo side by side, each with a
// line on what it does.

/// One way to bring a collection into Echo.
struct FetchCollectionAction: Identifiable {
    let id: String
    let title: String
    let detail: String
    let systemImage: String
    var prominent = false
    var disabled = false
    var busy = false
    let perform: () -> Void

    /// Downloads the songs into the library.
    static func download(count: Int, isAlbum: Bool = false, busy: Bool = false, perform: @escaping () -> Void) -> FetchCollectionAction {
        FetchCollectionAction(
            id: "download",
            title: EchoLocalization.string(count > 0 ? "fetch_collection_download" : "fetch_collection_all_in_echo"),
            detail: count > 0
                ? String(format: EchoLocalization.string(isAlbum ? "fetch_collection_download_album_detail" : "fetch_collection_download_detail"), count)
                : EchoLocalization.string("fetch_collection_all_in_echo_detail"),
            systemImage: count > 0 ? "arrow.down" : "checkmark",
            prominent: true,
            disabled: count == 0,
            busy: busy,
            perform: perform
        )
    }

    /// Makes a playlist in Echo and downloads what is missing.
    static func transfer(busy: Bool = false, disabled: Bool = false, perform: @escaping () -> Void) -> FetchCollectionAction {
        FetchCollectionAction(
            id: "transfer",
            title: EchoLocalization.string("fetch_collection_transfer"),
            detail: EchoLocalization.string("fetch_collection_transfer_detail"),
            systemImage: "music.note.list",
            disabled: disabled,
            busy: busy,
            perform: perform
        )
    }
}

struct FetchCollectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var detail: String? = nil
    var artworkURL: URL? = nil
    var symbol = "music.note.list"
    /// Artists show a round picture.
    var round = false
    var actions: [FetchCollectionAction] = []
    var message: String? = nil

    var body: some View {
        VStack(spacing: 18) {
            FetchCoverView(url: artworkURL, symbol: symbol, size: round ? 168 : 208, cornerRadius: round ? 84 : 22)
                .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
                .padding(.top, 6)

            VStack(spacing: 5) {
                Text(title)
                    .font(EchoDesign.sectionFont)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 8)

            if !actions.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(actions) { FetchCollectionActionTile(action: $0) }
                }
            }

            if let message {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy(duration: 0.3), value: message)
    }
}

private struct FetchCollectionActionTile: View {
    let action: FetchCollectionAction

    var body: some View {
        Button(action: action.perform) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    if action.busy {
                        ProgressView()
                            .tint(action.prominent ? .white : .accentColor)
                    } else {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 15, weight: .bold))
                    }
                }
                .frame(width: 32, height: 32)
                .foregroundStyle(action.prominent ? Color.accentColor : Color.white)
                .background(action.prominent ? Color.white : Color.accentColor, in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(action.prominent ? Color.white : Color.primary)
                        .lineLimit(2)
                    Text(action.detail)
                        .font(.caption)
                        .foregroundStyle(action.prominent ? Color.white.opacity(0.82) : Color.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(action.prominent ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(Color.primary.opacity(0.06)))
            }
            .overlay {
                if !action.prominent {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(HomePressStyle())
        .disabled(action.disabled || action.busy)
        .opacity(action.disabled ? 0.55 : 1)
    }
}

extension View {
    /// Places a collection header in a list, edge to edge without a row background.
    func fetchHeaderRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 10, trailing: 16))
    }
}
