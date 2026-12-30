import Foundation

/// Upgrades a streamed song to a better source once it has started, as BitChord does.
///
/// The song plays first from whichever source answered. A few seconds in, every source is asked
/// again, and if one has a higher bitrate the song is swapped for it at the same moment. Each song is
/// checked once per session. Off in data saver mode, offline, for local files, and when the setting
/// is off.
@MainActor
enum QualityUpgrade {
    private static var checked: Set<String> = []

    static func trackStarted(_ track: Track, player: LocalPlayer) {
        guard ProviderPrefs.shared.autoUpgradeOn, !ProviderPrefs.shared.dataSaverOn else { return }
        guard NetworkStatus.shared.isOnline else { return }
        guard let remote = RemoteAutoplay.shared.remote(forTrack: track.id) else { return }
        guard checked.insert(track.id).inserted else { return }

        Task {
            // Let the song start first. The upgrade only changes what is already playing.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let best = await StreamCache.shared.highestStreamTrack(for: remote) else {
                Trace.mark("auto quality: no source answered for \(track.title.prefix(18))")
                return
            }
            await MainActor.run {
                // The song may have changed while the sources were asked.
                guard let now = player.current, now.id == track.id else { return }
                guard best.bitrateKbps > now.bitrateKbps else {
                    Trace.mark("auto quality: \(now.bitrateKbps) kbps is already the best")
                    return
                }
                Trace.mark("auto quality: \(now.bitrateKbps) -> \(best.bitrateKbps) kbps")
                player.upgradeCurrent(to: best)
            }
        }
    }
}
