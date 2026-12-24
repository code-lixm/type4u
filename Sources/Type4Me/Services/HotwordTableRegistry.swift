import Foundation

/// Which providers offer a cloud hotword table, and how the Vocabulary page
/// finds them. A provider that has no public table API simply has no entry.
enum HotwordTableRegistry {
    private static let providers: [HotwordTableProvider] = [
        VolcanoHotwordTableProvider(),
        TencentHotwordTableProvider(),
        BailianHotwordTableProvider(),
    ]
    /// The provider that currently serves recognition, if it has cloud tables.
    static var current: HotwordTableProvider? {
        current(for: KeychainService.selectedASRProvider)
    }
    static func current(for provider: ASRProvider) -> HotwordTableProvider? {
        providers.first { $0.provider == provider }
    }
    static func provider(for provider: ASRProvider) -> HotwordTableProvider? {
        current(for: provider)
    }
}
