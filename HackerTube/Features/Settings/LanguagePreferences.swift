//
//  LanguagePreferences.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation
import Observation

/// The languages that the user wants to hear talks in, for the settings screen.
///
/// The device's languages are used until the user changes the list. See `docs/recording-selection.md`.
@MainActor
@Observable
final class LanguagePreferences {
    /// Where the order of the languages comes from. This determines whether a talk's original language goes first.
    enum Source {
        /// The system settings.
        case system
        /// The system settings, after the language that the user chose while watching a talk.
        case lastChosen
        /// The user arranged the languages in the app's settings.
        case arranged
    }

    /// Most preferred first, without duplicates.
    private(set) var languages: [Locale.LanguageCode] = []
    private(set) var source = Source.system

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let deviceLanguages: [Locale.LanguageCode]

    /// Languages that are common on media.ccc.de, or widely spoken by its audience.
    private static let commonLanguages: [Locale.LanguageCode] = [
        "ar", "cs", "de", "en", "es", "fr", "hr", "it", "ja", "nl", "pl", "pt", "ru", "zh",
    ]

    init(
        userDefaults: UserDefaults = .standard,
        deviceLanguages: [Locale.LanguageCode] = PlaybackPreferences.systemLanguages
    ) {
        self.userDefaults = userDefaults
        self.deviceLanguages = deviceLanguages
        reload()
    }

    /// The languages that can be added to the list, sorted by name.
    var availableLanguages: [Locale.LanguageCode] {
        Self.unique(Self.commonLanguages + deviceLanguages)
            .filter { !languages.contains($0) }
            .sorted { $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending }
    }

    /// Reads the preferences again, because choosing a language in the player changes them too.
    func reload() {
        let preferences = PlaybackPreferences(
            userDefaults: userDefaults, deviceLanguages: deviceLanguages, isDataConstrained: false)
        languages = Self.unique(preferences.chosenLanguages + preferences.deviceLanguages)
        source =
            if userDefaults.stringArray(forKey: UserDefaultsKey.arrangedLanguages.rawValue) != nil {
                .arranged
            } else if preferences.chosenLanguages.isEmpty {
                .system
            } else {
                .lastChosen
            }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        // This is the same as SwiftUI's `move(fromOffsets:toOffset:)`.
        let moved = source.map { languages[$0] }
        let insertionIndex = destination - source.count(in: 0..<destination)
        var languages = languages.filter { !moved.contains($0) }
        languages.insert(contentsOf: moved, at: insertionIndex)
        save(languages)
    }

    func remove(atOffsets offsets: IndexSet) {
        let removed = offsets.map { languages[$0] }
        save(languages.filter { !removed.contains($0) })
    }

    func add(_ language: Locale.LanguageCode) {
        save(Self.unique(languages + [language]))
    }

    /// Follows the system settings again.
    func reset() {
        userDefaults.removeObject(forKey: UserDefaultsKey.preferredLanguages.rawValue)
        userDefaults.removeObject(forKey: UserDefaultsKey.arrangedLanguages.rawValue)
        reload()
    }

    private func save(_ languages: [Locale.LanguageCode]) {
        userDefaults.set(languages.map(\.identifier), forKey: UserDefaultsKey.arrangedLanguages.rawValue)
        reload()
    }

    /// The system settings can have several regions of the same language, like British and American English.
    private static func unique(_ languages: [Locale.LanguageCode]) -> [Locale.LanguageCode] {
        languages.reduce(into: []) { result, language in
            if !result.contains(language) {
                result.append(language)
            }
        }
    }
}
