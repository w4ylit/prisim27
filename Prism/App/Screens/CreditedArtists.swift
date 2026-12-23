import SwiftUI

/// The artists on a record that has more than one, as a list of circles: each one's photo and
/// name. A row opens that artist's page.
///
/// The album's line says "Multiple artists" and no longer lists every name in the header, which
/// ran off the line on a long credit. The names are one tap away here instead.
struct CreditedArtistsSheet: View {
    let names: [String]

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Artists")
                        .font(Theme.title(20))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.bottom, 4)

                    ForEach(names, id: \.self) { name in
                        NavigationLink(
                            destination: LookupScreen(request: PageRequest(title: name, lookup: .artist(name)))
                        ) {
                            HStack(spacing: 14) {
                                CreditedArtistAvatar(name: name, size: 56)
                                Text(name)
                                    .font(Theme.title(17))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.textTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
    }
}

/// An artist's photo in a circle. The photo is the artist page's own picture, looked up by name
/// once and kept for the session; until it arrives, the placeholder shows.
struct CreditedArtistAvatar: View {
    let name: String
    var size: CGFloat = 56

    @State private var url: URL?

    var body: some View {
        RemoteArtwork(url: url, size: size, radius: size / 2)
            .task(id: name) {
                guard let id = await PageLookup.artistID(named: name),
                      let page = try? await YTArtist.page(browseID: id),
                      let picture = page.artworkURL
                else { return }
                url = picture
            }
    }
}
