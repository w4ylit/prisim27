import SwiftUI
import Perception

// MARK: - Labels

/// Uppercase section label with the accent tick, as in Crest's list headers.
struct SectionLabel: View {
    let text: String

    var body: some View {
        WithPerceptionTracking {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 12)
                    .clipShape(Capsule())
                Text(text.uppercased())
                    .font(Theme.micro())
                    .letterSpacing(1.4)
                    .foregroundColor(Theme.textSecondary)
            }
            .accessibilityAddTraits(.isHeader)
    
        }
    }
}

/// The chunky outlined pill used for Play All / Shuffle All.
struct PillButton: View {
    let title: String
    let systemImage: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        WithPerceptionTracking {
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .semibold))
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(prominent ? Theme.background : Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(prominent ? Theme.accent : Theme.panelLift)
                .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .strokeBorder(prominent ? Color.clear : Theme.edgeStrong, lineWidth: 1)
                )
            }
            .buttonStyle(PressShrinkStyle())
    
        }
    }
}

/// Press feedback shared by keys and pills (Crest's keys dim and shrink).
struct PressShrinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The press for cards and rows: a small, quick give, so a tap has an answer without the bounce
/// of `PressShrinkStyle`.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

/// A circular transport key.
struct KeyButton: View {
    let systemImage: String
    var size: CGFloat = 40
    var filled = false
    /// The record's own colour when the caller has one — a player lit by the
    /// cover looks like it belongs to the song instead of to the app.
    var tint: Color = Theme.accent
    let action: () -> Void

    /// White glyphs on a white panel are the one thing a pastel cover must not do, so the
    /// key takes the player's ink when there is one. Outside the player there is none and
    /// the default is the app's own light-on-dark, which is what this always was.
    @Environment(\.playerInk) private var ink

    var body: some View {
        WithPerceptionTracking {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundColor(filled ? Theme.background : ink.primary)
                    .frame(width: size, height: size)
                    .background(filled ? tint : (ink.isLight ? Color(white: 0.86) : Theme.panelLift))
                    .clipShape(Circle())
                    .overlay(
                        Circle().strokeBorder(
                            filled ? Color.clear : (ink.isLight ? Color.black.opacity(0.10) : Theme.edgeStrong),
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(PressShrinkStyle())
    
        }
    }
}

// MARK: - Cards

/// Crest's stat card: a micro title, one big value, small supporting lines.
struct StatCard<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 6) {
                Text(title.uppercased())
                    .font(Theme.micro(10))
                    .letterSpacing(1.3)
                    .foregroundColor(Theme.textTertiary)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .panel(radius: Theme.corner, fill: Theme.panel)
    
        }
    }
}

/// Artwork with the app's rounded corner, from embedded tag data.
struct ArtworkView: View {
    let image: UIImage?
    var size: CGFloat = 44
    var radius: CGFloat = Theme.artCorner

    var body: some View {
        WithPerceptionTracking {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Theme.panelLift, Theme.panel],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.32, weight: .semibold))
                            .foregroundColor(Theme.textTertiary)
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    
        }
    }
}

// MARK: - Rows

/// A library row: art, title, artist, and the real format readout.
struct TrackRow: View {
    let track: Track
    var isCurrent = false
    var showsTech = true
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    /// The metadata sheet, opened by holding the row. The owner asked for a long press on a song
    /// to reach it, and a row is where songs are: one place, so every list in the app gets it.
    @State private var showingInfo = false

    var body: some View {
        WithPerceptionTracking {
            HStack(spacing: 12) {
                ArtworkView(image: track.artwork, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(Theme.title(15))
                        .foregroundColor(isCurrent ? Theme.accent : Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(track.artistKey)
                            .font(Theme.body(13))
                            .foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                        if track.isHiRes {
                            Text("HI-RES")
                                .font(Theme.micro(9))
                                .letterSpacing(0.8)
                                .foregroundColor(Theme.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1)
                                )
                        }
                    }
                }
                Spacer(minLength: 8)
                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Theme.accent)
                } else if showsTech {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(track.format)
                            .font(Theme.micro(10))
                            .letterSpacing(0.8)
                            .foregroundColor(Theme.textSecondary)
                        Text(Fmt.time(track.duration))
                            .font(Theme.mono(10))
                            .foregroundColor(Theme.textTertiary)
                    }
                }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .contextMenu {
                TrackMenuItems(track: track, onInfo: { showingInfo = true })
            }
            .sheet(isPresented: $showingInfo) {
                SongInfoScreen(track: track)
            }
    
        }
    }
}

/// A group card (album or artist) for the grids.
struct GroupCard: View {
    let group: TrackGroup
    var width: CGFloat = 140

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 0) {
                ArtworkView(image: group.artwork, size: width, radius: 12)
                    .overlay(alignment: .topTrailing) {
                        if group.isHiRes {
                            Text("HI-RES")
                                .font(Theme.micro(9))
                                .letterSpacing(0.8)
                                .foregroundColor(Theme.background)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Theme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .padding(6)
                        }
                    }
                Text(group.title)
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                    .padding(.top, 8)
                Text(group.subtitle)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
    
        }
    }
}

/// Empty-state copy, centred.
struct EmptyNote: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        WithPerceptionTracking {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .regular))
                    .foregroundColor(Theme.textTertiary)
                Text(title)
                    .font(Theme.title(17))
                    .foregroundColor(Theme.textPrimary)
                Text(message)
                    .font(Theme.body(14))
                    .foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 48)
    
        }
    }
}
