//
//  LanguagePreferencesTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation
import Testing

@testable import HackerTube

@MainActor
@Suite struct LanguagePreferencesTests {
    let userDefaults: UserDefaults

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: "LanguagePreferencesTests-\(UUID().uuidString)"))
    }

    func makePreferences(device: [Locale.LanguageCode] = ["en", "de", "nl"]) -> LanguagePreferences {
        LanguagePreferences(userDefaults: userDefaults, deviceLanguages: device)
    }

    /// The language in which a talk with English, German and French audio is played.
    func playedLanguage(original: Locale.LanguageCode = "en") -> Locale.LanguageCode? {
        let preferences = PlaybackPreferences(
            userDefaults: userDefaults, deviceLanguages: ["en", "de", "nl"], isDataConstrained: false)
        return RecordingChooser().preferredLanguage(
            from: ["en", "de", "fr"], originalLanguage: original, preferences: preferences)
    }

    @Test func `Follows the system until the list is changed`() {
        let preferences = makePreferences(device: ["en", "de", "en"])
        #expect(preferences.languages == ["en", "de"])
        #expect(preferences.source == .system)
    }

    @Test(arguments: [
        (0, 3, ["de", "nl", "en"]),
        (0, 2, ["de", "en", "nl"]),
        (2, 0, ["nl", "en", "de"]),
        (1, 1, ["en", "de", "nl"]),
    ] as [(Int, Int, [Locale.LanguageCode])])
    func `Moves a language`(source: Int, destination: Int, expected: [Locale.LanguageCode]) {
        let preferences = makePreferences()
        preferences.move(fromOffsets: [source], toOffset: destination)
        #expect(preferences.languages == expected)
        #expect(makePreferences().languages == expected, "The order is saved")
        #expect(makePreferences().source == .arranged)
    }

    @Test func `The order wins over the original language`() {
        #expect(playedLanguage() == "en")
        makePreferences().move(fromOffsets: [1], toOffset: 0)
        #expect(playedLanguage() == "de")
    }

    @Test func `Removed languages are not used anymore`() {
        let preferences = makePreferences()
        preferences.remove(atOffsets: [0, 1])
        #expect(preferences.languages == ["nl"])
        #expect(preferences.availableLanguages.contains("de"))
        #expect(playedLanguage(original: "fr") == "fr")
    }

    @Test func `Plays the original language when the list is empty`() {
        let preferences = makePreferences()
        preferences.remove(atOffsets: [0, 1, 2])
        #expect(makePreferences().languages.isEmpty)
        #expect(playedLanguage(original: "fr") == "fr")
    }

    @Test func `Subtitles follow the order, unless another language was chosen for the talk`() {
        func subtitles(_ available: [Locale.LanguageCode], chosen: Locale.LanguageCode? = nil) -> Locale.LanguageCode? {
            PlaybackPreferences.subtitleLanguage(from: available, chosen: chosen, in: userDefaults)
        }
        #expect(subtitles(["en", "de"]) == nil, "The system chooses until the list is changed")

        makePreferences().move(fromOffsets: [1], toOffset: 0)
        #expect(subtitles(["en", "de"]) == "de")
        #expect(subtitles(["fr", "en"]) == "en")
        #expect(subtitles(["fr"]) == nil)
        #expect(subtitles(["en", "de"], chosen: "en") == "en")
        #expect(subtitles(["de"], chosen: "en") == "de", "The chosen language isn't available")
    }

    @Test func `Adds a language at the end`() {
        let preferences = makePreferences()
        #expect(preferences.availableLanguages.contains("fr"))
        preferences.add("fr")
        #expect(preferences.languages == ["en", "de", "nl", "fr"])
        #expect(!preferences.availableLanguages.contains("fr"))
    }

    @Test func `Choosing a language in the player moves it to the top`() {
        let preferences = makePreferences()
        preferences.move(fromOffsets: [2], toOffset: 0)
        PlaybackPreferences.saveChosenLanguage("de", in: userDefaults)
        preferences.reload()
        #expect(preferences.languages == ["de", "nl", "en"])
    }

    @Test func `Shows the language that was chosen in the player, and can undo that`() {
        PlaybackPreferences.saveChosenLanguage("de", in: userDefaults)
        let preferences = makePreferences()
        #expect(preferences.languages == ["de", "en", "nl"])
        #expect(preferences.source == .lastChosen)

        preferences.reset()
        #expect(preferences.languages == ["en", "de", "nl"])
        #expect(preferences.source == .system)
        #expect(playedLanguage() == "en")
    }
}
