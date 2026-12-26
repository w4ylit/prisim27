import Foundation

/// Which sources are switched on, as the Providers page sets them. Like BitChord's Sources screen:
/// a source that is off is not asked at all. YouTube Music has no switch; it is the last resort.
///
/// Add-ons are kept here by address rather than in the add-on list, so the Keychain entry that
/// holds the list does not change when a switch is flipped. Everything defaults to on, which is
/// what the app did before this page existed.
final class ProviderPrefs: ObservableObject {
    static let shared = ProviderPrefs()

    @Published var jioSaavnOn: Bool {
        didSet { defaults.set(jioSaavnOn, forKey: Keys.jioSaavn) }
    }

    /// Data saver: on, the add-ons are not asked at all, and only JioSaavn and YouTube Music are
    /// used. Off by default.
    @Published var dataSaverOn: Bool {
        didSet { defaults.set(dataSaverOn, forKey: Keys.dataSaver) }
    }

    /// Faster loading: every source is asked at once and the first address that answers is played.
    /// Off by default, so the order of the sources stays as it was. Only sources that are on are asked.
    @Published var fasterLoadingOn: Bool {
        didSet { defaults.set(fasterLoadingOn, forKey: Keys.fasterLoading) }
    }

    /// Upgrade quality automatically: a few seconds after a streamed song starts, the other sources are
    /// asked and the song is swapped for a higher-bitrate one. On by default.
    @Published var autoUpgradeOn: Bool {
        didSet { defaults.set(autoUpgradeOn, forKey: Keys.autoUpgrade) }
    }

    /// Addon addresses that are switched off.
    @Published private(set) var addonsOff: Set<String> {
        didSet { defaults.set(Array(addonsOff), forKey: Keys.addonsOff) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let jioSaavn = "prism.providers.jiosaavn.v1"
        static let addonsOff = "prism.providers.addonsOff.v1"
        static let dataSaver = "prism.providers.dataSaver.v1"
        static let fasterLoading = "prism.providers.fasterLoading.v1"
        static let autoUpgrade = "prism.providers.autoUpgrade.v1"
    }

    private init() {
        jioSaavnOn = defaults.object(forKey: Keys.jioSaavn) as? Bool ?? true
        addonsOff = Set(defaults.stringArray(forKey: Keys.addonsOff) ?? [])
        dataSaverOn = defaults.object(forKey: Keys.dataSaver) as? Bool ?? false
        fasterLoadingOn = defaults.object(forKey: Keys.fasterLoading) as? Bool ?? false
        autoUpgradeOn = defaults.object(forKey: Keys.autoUpgrade) as? Bool ?? false
    }

    func isAddonOn(_ base: String) -> Bool {
        !addonsOff.contains(base)
    }

    func setAddon(_ base: String, on: Bool) {
        if on {
            addonsOff.remove(base)
        } else {
            addonsOff.insert(base)
        }
    }
}
