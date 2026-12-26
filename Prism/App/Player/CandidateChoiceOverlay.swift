import SwiftUI

/// The popup that asks which recording is the one.
///
/// The owner's description, exactly: translucent, and each row carries the artwork, the artists,
/// the record and the duration — the four things that can tell two editions of one song apart.
/// Nothing else is offered: no scores, no sources, no explanation of why it is asking.
struct CandidateChoiceOverlay: View {
    let question: CandidateChooser.Question

    var body: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture { CandidateChooser.shared.dismiss() }

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Which recording?")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                    Text(question.artist.isEmpty ? question.title : "\(question.title) — \(question.artist)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 10)

                ForEach(question.options) { option in
                    Button {
                        CandidateChooser.shared.choose(option)
                    } label: {
                        HStack(spacing: 10) {
                            RemoteArtwork(url: option.song.artworkURL, size: 44, radius: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    // The explicit badge is for the listener to see only. The
                                    // matcher never reads it: a clean and an explicit cut of one
                                    // song are the same recording.
                                    if option.song.isExplicit {
                                        Text("E")
                                            .font(.system(size: 9, weight: .heavy))
                                            .foregroundColor(.black.opacity(0.8))
                                            .padding(.horizontal, 3)
                                            .padding(.vertical, 1)
                                            .background(
                                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                    .fill(Color.white.opacity(0.75))
                                            )
                                            .accessibilityLabel("Explicit")
                                    }
                                    Text(option.song.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                }
                                Text(line(for: option.song))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundColor(.white.opacity(0.6))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if option.song.duration > 0 {
                                Text(Fmt.time(option.song.duration))
                                    .font(Theme.mono(10))
                                    .foregroundColor(.white.opacity(0.5))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 11)
            }
            .background(
                GlassSurface(radius: 20, tint: .black, strength: 0.45)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 26)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    /// "Artist · Album", and whichever of the two exists.
    private func line(for song: SaavnSong) -> String {
        [song.artist, song.album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
