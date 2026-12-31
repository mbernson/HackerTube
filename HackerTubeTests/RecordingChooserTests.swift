//
//  RecordingChooserTests.swift
//  HackerTubeTests
//

import Foundation
import Testing
@testable import HackerTube
@testable import MediaCCCApi

@Suite("RecordingChooser")
struct RecordingChooserTests {
    let chooser = RecordingChooser()

    /// Chooses from all recordings of a talk, like the app does.
    func choose(
        _ recordings: [Recording], original: Locale.LanguageCode? = "en",
        preferences: PlaybackPreferences = PlaybackPreferences(deviceLanguages: ["en"])
    ) -> RecordingChooser.Choice? {
        chooser.choose(
            from: chooser.candidates(from: recordings), originalLanguage: original, preferences: preferences)
    }

    // MARK: Formats

    /// These are all types that media.ccc.de uses.
    @Test(arguments: [
        ("video/mp4", true),
        ("video/webm", false),
        ("video/webm;codecs=av01", false),
        ("video/ogg", false),
        ("audio/mpeg", true),
        ("audio/ogg", true),
        ("audio/opus", false),
        ("text/vtt", false),
        ("application/x-subrip", false),
        ("application/pdf", false),
        ("application/dash+xml", false),
        ("application/vnd.apple.mpegurl", false),
    ])
    func `Playable formats`(mimeType: String, isPlayable: Bool) {
        #expect(chooser.canPlay(recording: .make(mimeType: mimeType)) == isPlayable)
    }

    @Test func `Chooses nothing when there is nothing to play`() {
        #expect(choose([]) == nil)
        #expect(choose([.make(mimeType: "video/webm"), .make(mimeType: "text/vtt")]) == nil)
    }

    // MARK: Slides

    @Test func `Prefers a normal video over better slides`() {
        let recordings: [Recording] = [
            .make(mimeType: "video/mp4", isHighQuality: true, language: "eng-deu", folder: "slides-h264-hd"),
            .make(mimeType: "video/mp4", filename: "normal", folder: "h264-sd"),
        ]
        #expect(choose(recordings)?.recording.filename == "normal")
        #expect(chooser.qualities(in: chooser.candidates(from: recordings)) == [.sd], "Slides are not an option")
    }

    @Test func `Plays slides when there is no other video that can be played`() {
        let recordings: [Recording] = [
            .make(mimeType: "audio/mpeg", folder: "mp3"),
            .make(mimeType: "video/webm", isHighQuality: true, folder: "webm-hd"),
            .make(mimeType: "video/mp4", isHighQuality: true, filename: "slides", folder: "slides-h264-hd"),
        ]
        #expect(choose(recordings)?.recording.filename == "slides")
    }

    // MARK: Quality

    static let allQualities: [Recording] = [
        .make(mimeType: "audio/mpeg", filename: "audio"),
        .make(mimeType: "video/mp4", filename: "sd"),
        .make(mimeType: "video/mp4", isHighQuality: true, filename: "hd"),
    ]

    @Test(arguments: [
        (RecordingQuality.hd, false, "hd"),
        (.sd, false, "sd"),
        (.audio, false, "audio"),
        (.hd, true, "sd"),
        (.sd, true, "sd"),
        (.audio, true, "audio"),
    ])
    func `Starts in the preferred quality, but not in HD in Low Data Mode`(
        quality: RecordingQuality, isDataConstrained: Bool, expected: String
    ) {
        let preferences = PlaybackPreferences(quality: quality, isDataConstrained: isDataConstrained)
        #expect(choose(Self.allQualities, preferences: preferences)?.recording.filename == expected)
    }

    @Test(arguments: [
        (["audio", "sd"], RecordingQuality.hd, "sd"),
        (["audio", "hd"], .sd, "hd"),
        (["audio"], .hd, "audio"),
        (["sd", "hd"], .audio, "hd"),
    ])
    func `Falls back to another quality, video first`(
        available: [String], quality: RecordingQuality, expected: String
    ) {
        let recordings = Self.allQualities.filter { available.contains($0.filename) }
        let preferences = PlaybackPreferences(quality: quality)
        #expect(choose(recordings, preferences: preferences)?.recording.filename == expected)
    }

    @Test func `Quality is more important than language`() {
        let recordings: [Recording] = [
            .make(mimeType: "audio/mpeg", language: "eng"),
            .make(mimeType: "video/mp4", language: "eng"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "deu", filename: "hd"),
        ]
        #expect(choose(recordings)?.recording.filename == "hd")
    }

    @Test(arguments: [
        // German is only available in SD, French only as audio.
        (["de", "en"], RecordingQuality.hd, false, "sd-deu", "de"),
        (["en", "de"], .hd, false, "hd-eng", "en"),
        (["en", "de"], .sd, false, "sd-eng", "en"),
        (["fr", "de"], .hd, false, "sd-deu", "de"),
        (["fr"], .hd, false, "hd-eng", "en"),
        ([], .hd, false, "hd-eng", "en"),
        // Spanish is only available in HD, which isn't used to get a language when data is limited.
        (["es", "de"], .sd, false, "hd-spa", "es"),
        (["es", "de"], .hd, true, "sd-deu", "de"),
    ] as [([Locale.LanguageCode], RecordingQuality, Bool, String, Locale.LanguageCode)])
    func `Arranged languages are more important than quality`(
        arranged: [Locale.LanguageCode], quality: RecordingQuality, isDataConstrained: Bool, filename: String,
        language: Locale.LanguageCode
    ) {
        let recordings: [Recording] = [
            .make(mimeType: "audio/mpeg", language: "fra", filename: "audio-fra"),
            .make(mimeType: "video/mp4", language: "eng", filename: "sd-eng"),
            .make(mimeType: "video/mp4", language: "deu", filename: "sd-deu"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "eng", filename: "hd-eng"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "spa", filename: "hd-spa"),
        ]
        let choice = choose(
            recordings,
            preferences: PlaybackPreferences(
                quality: quality, chosenLanguages: arranged, hasArrangedLanguages: true,
                isDataConstrained: isDataConstrained))
        #expect(choice?.recording.filename == filename)
        #expect(choice?.language == language)
    }

    @Test func `Arranged languages are used when there is only audio`() {
        let choice = choose(
            [
                .make(mimeType: "audio/mpeg", language: "eng", filename: "eng"),
                .make(mimeType: "audio/mpeg", language: "deu", filename: "deu"),
            ],
            preferences: PlaybackPreferences(chosenLanguages: ["de"], hasArrangedLanguages: true))
        #expect(choice?.recording.filename == "deu")
    }

    // MARK: Language

    @Test(arguments: [
        // The original is played when the user understands it, even if another language is more preferred.
        ([], ["de", "en"], "en"),
        ([], ["en", "de"], "en"),
        ([], ["de"], "de"),
        ([], ["nl", "fr", "de"], "fr"),
        ([], ["nl"], "en"),
        ([], [], "en"),
        // A language that was chosen before always goes first.
        (["de"], ["en"], "de"),
        (["nl"], ["en"], "en"),
        (["nl", "fr"], ["en"], "fr"),
    ] as [([Locale.LanguageCode], [Locale.LanguageCode], Locale.LanguageCode)])
    func `Language of an English talk`(
        chosen: [Locale.LanguageCode], device: [Locale.LanguageCode], expected: Locale.LanguageCode
    ) {
        let preferences = PlaybackPreferences(chosenLanguages: chosen, deviceLanguages: device)
        let choice = choose(
            [.make(mimeType: "video/mp4", language: "deu-eng-fra")], original: "en", preferences: preferences)
        #expect(choice?.language == expected)
    }

    @Test func `Uses the file with the most languages that has the chosen one`() {
        let recordings: [Recording] = [
            .make(mimeType: "video/mp4", language: "eng", filename: "eng"),
            .make(mimeType: "video/mp4", language: "deu-fra-spa", filename: "without-english"),
            .make(mimeType: "video/mp4", language: "deu-eng", filename: "first"),
            .make(mimeType: "video/mp4", language: "eng-deu", filename: "second"),
        ]
        #expect(choose(recordings)?.recording.filename == "first", "Equal files keep the order of the API")
    }

    @Test func `Plays recordings and talks without a language`() {
        let choice = choose([.make(mimeType: "video/mp4", language: "", filename: "video")], original: nil)
        #expect(choice?.recording.filename == "video")
        #expect(choice?.language == nil)
        #expect(choose([.make(mimeType: "video/mp4", language: "deu")], original: nil)?.language == "de")
    }

    // MARK: Real data

    @Test(arguments: [
        ("event-39c3-a-post-american-enshittification-resistant-internet", ["de", "en"], "en", "eng-deu-fra"),
        ("event-39c3-all-my-deutschlandtickets-gone-fraud-at-an-industrial-scale", ["de"], "de", "eng-deu-fra"),
        (
            "event-39c3-cpu-entwicklung-in-factorio-vom-d-flip-flop-bis-zum-eigenen-betriebssystem",
            ["en", "de"], "de", "deu-eng"
        ),
    ] as [(String, [Locale.LanguageCode], Locale.LanguageCode, String)])
    func `Chooses the HD file with all languages for real talks`(
        file: String, device: [Locale.LanguageCode], language: Locale.LanguageCode, fileLanguages: String
    ) throws {
        struct TalkJSON: Decodable {
            let original_language: String
            let recordings: [Recording]
        }
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "TestData/\(file).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .formatted(CustomISO8601DateFormatter())
        let talk = try decoder.decode(TalkJSON.self, from: Data(contentsOf: url))

        let choice = try #require(
            choose(
                talk.recordings, original: Locale.LanguageCode(apiCode: talk.original_language),
                preferences: PlaybackPreferences(deviceLanguages: device)))
        #expect(choice.language == language)
        #expect(choice.recording.language == fileLanguages)
        #expect(choice.recording.folder == "h264-hd")
    }
}

// MARK: - Test Helpers

extension Recording {
    static func make(
        mimeType: String,
        isHighQuality: Bool = false,
        language: String = "eng",
        filename: String = UUID().uuidString,
        folder: String = "",
        width: Int? = nil,
        height: Int? = nil
    ) -> Recording {
        Recording(
            size: nil,
            length: nil,
            mimeType: mimeType,
            language: language,
            filename: filename,
            state: "new",
            folder: folder,
            isHighQuality: isHighQuality,
            width: width,
            height: height,
            updatedAt: Date(),
            recordingURL: URL(string: "https://example.com/r")!,
            url: URL(string: "https://example.com/")!,
            eventURL: URL(string: "https://example.com/e")!,
            conferenceURL: URL(string: "https://example.com/c")!
        )
    }
}
