import SwiftUI
import Perception

/// A "See all" page from YouTube Music: the whole list behind a shelf. Its cells are shown as
/// YouTube Music gives them. A song plays, and an album, playlist or artist opens its own page
/// through the same destination every other card uses.
struct ShelfPageScreen: View {
    let title: String
    let browseID: String
    let params: String?

    @Environment(\.presentationMode) private var presentation
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @State private var page: SectionPage?
    @State private var loading = false
    @State private var failed = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        presentation.wrappedValue.dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Theme.textPrimary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressShrinkStyle())
                    .accessibilityLabel("Back")

                    Text(title)
                        .font(Theme.display(26))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.top, 4)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: Theme.sectionGap) {
                        if let page {
                            if !page.items.isEmpty {
                                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                                    ForEach(page.items) { item in
                                        cell(item)
                                    }
                                }
                            }
                            ForEach(page.shelves) { shelf in
                                SectionLabel(text: shelf.title)
                                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                                    ForEach(shelf.items) { item in
                                        cell(item)
                                    }
                                }
                            }
                            if page.items.isEmpty && page.shelves.isEmpty {
                                note("Nothing is listed here yet.")
                            }
                        } else if failed {
                            note("This page did not load. Pull to try again.")
                        } else if loading {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.top, 24)
                        }
                    }
                    .padding(.bottom, 8)
                }
                .refreshable { await load() }
                .bottomContentInset()
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 4)
            .background(Theme.background.ignoresSafeArea())
            .navigationBarHidden(true)
            .keepsSwipeBack()
            .task { await load() }
    
        }
    }

    private func load() async {
        loading = true
        failed = false
        do {
            page = try await YTMusicHome.sectionPage(browseID: browseID, params: params)
        } catch {
            failed = true
        }
        loading = false
    }

    // MARK: - Cells

    /// A card that plays when it is a song and opens when it is a collection or an artist.
    @ViewBuilder
    private func cell(_ item: HomeItem) -> some View {
        if item.videoID == nil, let browseID = item.browseID {
            NavigationLink(destination: RemoteDestination(title: item.title, browseID: browseID)) {
                cellLabel(item)
            }
            .buttonStyle(RowPressStyle())
            .homeItemMenu(item)
        } else if item.videoID != nil {
            Button {
                play(item)
            } label: {
                cellLabel(item)
            }
            .buttonStyle(RowPressStyle())
            .homeItemMenu(item)
        }
    }

    private func cellLabel(_ item: HomeItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            RemoteArtwork(url: item.artworkURL, size: 136, radius: 8)
            Text(item.title)
                .font(Theme.body(12))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
            Text(item.subtitle)
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The same path a card on Home takes: the player opens on the tap, and the audio follows.
    private func play(_ item: HomeItem) {
        guard let remote = item.remote else { return }
        player.prepare(StreamCache.shared.placeholder(for: remote))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.begin(remote, player: player) }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(13))
            .foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 16)
    }
}
