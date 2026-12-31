//
//  PlaybackPreferences.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation

/// The user's preferences and circumstances that determine which recording is played.
struct PlaybackPreferences: Equatable {
    /// The video quality that the user chose before.
    var quality: RecordingQuality = .hd
    /// The languages that the user chose in the app, most preferred first.
    var chosenLanguages: [Locale.LanguageCode] = []
    /// The languages from the system settings, most preferred first. This is empty when the user arranged the languages in
    /// the app's settings, because those replace the system's.
    var deviceLanguages: [Locale.LanguageCode] = []
    /// Whether the user arranged the languages in the app's settings. Their order is then more important than the quality.
    var hasArrangedLanguages = false
    /// Whether the user has asked to use less data, by turning on low data mode in the app's settings, or Low Data Mode
    /// for the current network.
    var isDataConstrained = false

    /// The quality to start a talk in, if it is available.
    var initialQuality: RecordingQuality {
        isDataConstrained && quality == .hd ? .sd : quality
    }
}

extension PlaybackPreferences {
    static var systemLanguages: [Locale.LanguageCode] {
        let locales =
            if #available(iOS 26, tvOS 26, *) {
                Locale.preferredLocales
            } else {
                Locale.preferredLanguages.map(Locale.init(identifier:))
            }
        return locales.compactMap(\.language.languageCode)
    }

    init(userDefaults: UserDefaults, deviceLanguages: [Locale.LanguageCode], isDataConstrained: Bool) {
        let arrangedLanguages = userDefaults.stringArray(forKey: UserDefaultsKey.arrangedLanguages.rawValue)
        self.init(
            deviceLanguages: arrangedLanguages == nil ? deviceLanguages : [],
            hasArrangedLanguages: arrangedLanguages != nil,
            isDataConstrained: isDataConstrained || userDefaults.lowDataModeEnabled
        )
        if let quality = userDefaults.string(forKey: UserDefaultsKey.preferredQuality.rawValue)
            .flatMap(RecordingQuality.init)
        {
            self.quality = quality
        }
        let chosenLanguages =
            arrangedLanguages ?? userDefaults.stringArray(forKey: UserDefaultsKey.preferredLanguages.rawValue) ?? []
        self.chosenLanguages = chosenLanguages.map { Locale.LanguageCode($0) }
    }

    /// Remembers a choice that the user made, for the next talks.
    func remember(_ choice: PlaybackOptions.Choice, in userDefaults: UserDefaults) {
        switch choice {
        case .quality(let quality):
            // Only listening to the audio is a choice for a single talk, but the video quality is remembered. In low
            // data mode it isn't, because the choice may not apply to other networks, or once the mode is turned off.
            guard quality != .audio, !isDataConstrained else { return }
            userDefaults.set(quality.rawValue, forKey: UserDefaultsKey.preferredQuality.rawValue)
        case .languageOption(let recording):
            // Choosing a file with multiple languages doesn't tell which one the user prefers.
            guard recording.languages.count == 1 else { return }
            Self.saveChosenLanguage(recording.languages[0], in: userDefaults)
        }
    }

    /// Remembers the language that the user chose, for the next talks.
    ///
    /// If the user arranged the languages in the settings, this one is moved to the top and the others are kept.
    static func saveChosenLanguage(_ language: Locale.LanguageCode, in userDefaults: UserDefaults) {
        if let arranged = userDefaults.stringArray(forKey: UserDefaultsKey.arrangedLanguages.rawValue) {
            userDefaults.set(
                [language.identifier] + arranged.filter { $0 != language.identifier },
                forKey: UserDefaultsKey.arrangedLanguages.rawValue)
        } else {
            userDefaults.set([language.identifier], forKey: UserDefaultsKey.preferredLanguages.rawValue)
        }
    }

    /// Chooses the subtitles to show, when the system shows subtitles.
    /// - Parameter chosen: The language that the user chose for this talk, if any.
    /// - Returns: `nil` to leave the choice to the system.
    static func subtitleLanguage(
        from available: [Locale.LanguageCode], chosen: Locale.LanguageCode?, in userDefaults: UserDefaults
    ) -> Locale.LanguageCode? {
        guard let arranged = userDefaults.stringArray(forKey: UserDefaultsKey.arrangedLanguages.rawValue)
        else { return nil }
        return ([chosen].compactMap(\.self) + arranged.map { Locale.LanguageCode($0) })
            .first(where: available.contains)
    }
}
