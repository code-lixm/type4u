import Foundation
import Type4MeIntelliSenseCore

struct AppleASRConfig: ASRProviderConfig, Sendable {

    static let provider = ASRProvider.apple
    static var displayName: String { L("Apple 语音识别", "Apple Speech") }
    static var defaultLocaleIdentifier: String {
        LocaleRegionService.resolvedLocale().bcp47Locale
    }
    static var supportedLocales: [FieldOption] {
        SupportedLocaleRegion.allCases.map { region in
            FieldOption(
                value: region.bcp47Locale,
                label: "\(region.nativeDisplayName) (\(region.bcp47Locale))"
            )
        }
    }
    static var credentialFields: [CredentialField] {
        [
            CredentialField(
                key: "localeIdentifier",
                label: L("识别语言", "Recognition Language"),
                placeholder: defaultLocaleIdentifier,
                isSecure: false,
                isOptional: true,
                defaultValue: defaultLocaleIdentifier,
                options: supportedLocales
            )
        ]
    }

    let localeIdentifier: String

    init?(credentials: [String: String]) {
        self.localeIdentifier = credentials["localeIdentifier"]?.isEmpty == false
            ? credentials["localeIdentifier"]!
            : Self.defaultLocaleIdentifier
    }

    func toCredentials() -> [String: String] {
        ["localeIdentifier": localeIdentifier]
    }

    var isValid: Bool { true }
}
