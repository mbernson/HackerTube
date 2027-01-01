//
//  TalkViewModelTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import Foundation
import Testing
import UIKit

@testable import HackerTube
@testable import MediaCCCApi

@MainActor
@Suite struct TalkViewModelTests {
    /// The same variety of recordings as talks from recent congresses.
    static let recordings: [Recording] = [
        .make(mimeType: "text/vtt", isHighQuality: true, language: "eng", filename: "subtitles"),
        .make(mimeType: "video/webm", isHighQuality: true, language: "eng-deu-fra", filename: "webm"),
        .make(mimeType: "audio/mpeg", language: "deu", filename: "audio-deu"),
        .make(mimeType: "audio/mpeg", language: "eng", filename: "audio-eng"),
        .make(mimeType: "video/mp4", isHighQuality: true, language: "deu", filename: "hd-deu"),
        .make(mimeType: "video/mp4", isHighQuality: true, language: "fra", filename: "hd-fra"),
        .make(mimeType: "video/mp4", isHighQuality: true, language: "eng-deu-fra", filename: "hd-multi"),
        .make(mimeType: "video/mp4", language: "eng-deu-fra", filename: "sd-multi"),
    ]

    let userDefaults: UserDefaults

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: "TalkViewModelTests-\(UUID().uuidString)"))
    }

    /// Every language has its own files, like with older talks.
    static let separateRecordings: [Recording] = [
        .make(mimeType: "audio/mpeg", language: "deu", filename: "audio-deu"),
        .make(mimeType: "audio/mpeg", language: "eng", filename: "audio-eng"),
        .make(mimeType: "video/mp4", isHighQuality: true, language: "deu", filename: "hd-deu"),
        .make(mimeType: "video/mp4", isHighQuality: true, language: "fra", filename: "hd-fra"),
        .make(mimeType: "video/mp4", isHighQuality: true, language: "eng", filename: "hd-eng"),
    ]

    /// The example talk is in English.
    func makeViewModel(
        languages: [Locale.LanguageCode], recordings: [Recording] = Self.recordings, isDataConstrained: Bool = false
    ) -> TalkViewModel {
        let viewModel = TalkViewModel(userDefaults: userDefaults, deviceLanguages: languages)
        viewModel.isDataConstrained = isDataConstrained
        viewModel.setRecordings(recordings, for: .example)
        return viewModel
    }

    @Test func `Offers one file when it has all languages`() {
        let viewModel = makeViewModel(languages: ["en"])
        #expect(viewModel.options?.qualities == [.hd, .sd, .audio])
        #expect(viewModel.options?.languageOptions.map(\.filename) == ["hd-multi"])
    }

    @Test func `Offers the files of the selected quality, with the original language first`() {
        let viewModel = makeViewModel(languages: ["en"], recordings: Self.separateRecordings)
        #expect(viewModel.options?.languageOptions.map(\.filename) == ["hd-eng", "hd-deu", "hd-fra"])
        viewModel.select(.quality(.audio))
        #expect(viewModel.options?.languageOptions.map(\.filename) == ["audio-eng", "audio-deu"])
    }

    @Test func `Offers files that partly have the same languages, but no duplicates`() {
        let viewModel = makeViewModel(languages: ["en"], recordings: [
            .make(mimeType: "video/mp4", isHighQuality: true, language: "fra", filename: "fra"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "deu-eng", filename: "deu-eng"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "eng-deu", filename: "eng-deu"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "deu", filename: "deu"),
        ])
        #expect(viewModel.options?.languageOptions.map(\.filename) == ["deu-eng", "fra"])
        #expect(viewModel.options?.languageOptions.first == viewModel.options?.selectedRecording)
    }

    @Test func `Names the languages of a file`() {
        let names = ["de", "en"].map { Locale.LanguageCode($0).localizedName }
        let multiple = Recording.make(mimeType: "video/mp4", language: "deu-eng", filename: "multiple")
        #expect(multiple.localizedLanguages?.contains("(\(names[0]), \(names[1]))") == true)
        #expect(multiple.localizedLanguagesSummary?.contains(names[0]) == false)
        let single = Recording.make(mimeType: "video/mp4", language: "deu", filename: "single")
        #expect(single.localizedLanguages == names[0])
        #expect(single.localizedLanguagesSummary == names[0])
    }

    @Test func `Starts in the preferred language, using the file with all languages`() {
        let viewModel = makeViewModel(languages: ["nl", "de"])
        #expect(viewModel.options?.selectedQuality == .hd)
        #expect(viewModel.options?.selectedLanguage == "de")
        #expect(viewModel.options?.selectedRecording.filename == "hd-multi")
    }

    @Test func `Starts in the original language when no preferred language is available`() {
        let viewModel = makeViewModel(languages: ["nl"])
        #expect(viewModel.options?.selectedLanguage == "en")
    }

    @Test func `Changing the quality keeps the language`() {
        let viewModel = makeViewModel(languages: ["de"])
        viewModel.select(.quality(.sd))
        #expect(viewModel.options?.selectedRecording.filename == "sd-multi")
        #expect(viewModel.options?.selectedLanguage == "de")
        viewModel.select(.quality(.audio))
        #expect(viewModel.options?.selectedRecording.filename == "audio-deu")
        #expect(viewModel.options?.selectedLanguage == "de")
    }

    @Test func `Changing the language keeps the quality`() throws {
        let viewModel = makeViewModel(languages: ["en"], recordings: Self.separateRecordings)
        try viewModel.selectFile("hd-fra")
        #expect(viewModel.options?.selectedQuality == .hd)
        #expect(viewModel.options?.selectedLanguage == "fr")
        #expect(viewModel.options?.selectedRecording.filename == "hd-fra")
    }

    @Test func `Choosing a file with multiple languages uses the preferred one and doesn't remember it`() throws {
        let recordings: [Recording] = [
            .make(mimeType: "video/mp4", isHighQuality: true, language: "fra", filename: "fra"),
            .make(mimeType: "video/mp4", isHighQuality: true, language: "eng-deu", filename: "eng-deu"),
        ]
        let viewModel = makeViewModel(languages: ["de"], recordings: recordings)
        try viewModel.selectFile("fra")
        try viewModel.selectFile("eng-deu")
        #expect(viewModel.options?.selectedLanguage == "de")
        #expect(makeViewModel(languages: ["de"], recordings: recordings).options?.selectedLanguage == "fr")
    }

    @Test func `Falls back to the original language when the quality doesn't have the selected one`() {
        let viewModel = makeViewModel(languages: ["fr"])
        viewModel.select(.quality(.audio))
        #expect(viewModel.options?.selectedRecording.filename == "audio-eng")
        #expect(viewModel.options?.selectedLanguage == "en")
    }

    @Test func `Remembers the video quality, but not audio only`() {
        let first = makeViewModel(languages: ["en"])
        first.select(.quality(.sd))
        first.select(.quality(.audio))
        #expect(makeViewModel(languages: ["en"]).options?.selectedQuality == .sd)
    }

    @Test func `Remembers the language for other talks`() throws {
        try makeViewModel(languages: ["en"], recordings: Self.separateRecordings).selectFile("hd-deu")
        #expect(makeViewModel(languages: ["en"]).options?.selectedLanguage == "de")
    }

    @Test func `Falling back to another language doesn't change the remembered one`() throws {
        let first = makeViewModel(languages: ["en"], recordings: Self.separateRecordings)
        try first.selectFile("hd-fra")
        first.select(.quality(.audio))
        #expect(first.options?.selectedLanguage == "en")
        #expect(makeViewModel(languages: ["en"]).options?.selectedLanguage == "fr")
    }

    @Test func `Low Data Mode starts in SD and doesn't change the remembered quality`() {
        let constrained = makeViewModel(languages: ["en"], isDataConstrained: true)
        #expect(constrained.options?.selectedQuality == .sd)
        constrained.select(.quality(.hd))
        #expect(constrained.options?.selectedQuality == .hd)
        constrained.select(.quality(.sd))
        #expect(makeViewModel(languages: ["en"]).options?.selectedQuality == .hd)
    }

    @Test func `Low data mode setting starts in SD and doesn't change the remembered quality`() {
        userDefaults.lowDataModeEnabled = true
        let constrained = makeViewModel(languages: ["en"])
        #expect(constrained.options?.selectedQuality == .sd)
        constrained.select(.quality(.hd))
        #expect(constrained.options?.selectedQuality == .hd)
        constrained.select(.quality(.sd))

        userDefaults.lowDataModeEnabled = false
        #expect(makeViewModel(languages: ["en"]).options?.selectedQuality == .hd)
    }

    @Test func `Aspect ratio stays the same for SD and audio`() {
        let viewModel = makeViewModel(languages: ["en"], recordings: [
            .make(mimeType: "audio/mpeg", filename: "audio", width: 0, height: 0),
            .make(mimeType: "video/mp4", filename: "sd", width: 720, height: 576),
            .make(mimeType: "video/mp4", isHighQuality: true, filename: "hd", width: 1920, height: 1080),
        ])
        let widescreen: CGFloat = 16 / 9
        for quality in RecordingQuality.allCases {
            viewModel.select(.quality(quality))
            #expect(viewModel.options?.selectedQuality == quality)
            #expect(viewModel.videoAspectRatio == widescreen)
        }
    }

    @Test func `Player menu shows the selected options and reports choices`() throws {
        let viewModel = makeViewModel(languages: ["en"], recordings: Self.separateRecordings)
        var changes = 0
        let options = try #require(viewModel.options)
        let playerMenu = UIMenu.playbackOptions(for: options) { choice in
            viewModel.select(choice)
            changes += 1
        }
        let menu = try #require(playerMenu)
        let sections = menu.children.compactMap { ($0 as? UIMenu)?.children as? [UIAction] }
        try #require(sections.map(\.count) == [2, 3])
        #expect(sections.map { $0.map(\.state) } == [[.on, .off], [.on, .off, .off]])

        // Choosing the current option again does nothing
        sections[0][0].performWithSender(nil, target: nil)
        #expect(changes == 0)

        sections[1][1].performWithSender(nil, target: nil)
        #expect(viewModel.options?.selectedLanguage == "de")
        #expect(changes == 1)

        sections[0][1].performWithSender(nil, target: nil)
        #expect(viewModel.options?.selectedQuality == .audio)
        #expect(changes == 2)
    }

    @Test func `Player menu leaves out the languages when they are all in one file`() throws {
        let options = try #require(makeViewModel(languages: ["en"]).options)
        let menu = try #require(UIMenu.playbackOptions(for: options, onSelect: { _ in }))
        #expect(menu.children.count == 1)
    }

    @Test func `Player menu is left out when there is nothing to choose`() throws {
        let viewModel = makeViewModel(
            languages: ["en"], recordings: [.make(mimeType: "video/mp4", language: "eng", filename: "video")])
        let options = try #require(viewModel.options)
        #expect(UIMenu.playbackOptions(for: options, onSelect: { _ in }) == nil)
    }

    @Test func `Has no options when nothing can be played`() {
        let viewModel = makeViewModel(languages: ["en"], recordings: [.make(mimeType: "video/webm", filename: "webm")])
        #expect(viewModel.options == nil)
        #expect(viewModel.currentTalk != nil)
    }

    @Test func `Handles recordings without a language`() {
        let viewModel = makeViewModel(
            languages: ["en"], recordings: [.make(mimeType: "video/mp4", language: "", filename: "video")])
        #expect(viewModel.options?.selectedRecording.filename == "video")
        #expect(viewModel.options?.selectedLanguage == nil)
        #expect(viewModel.options?.languageOptions.isEmpty == true)
    }

    @Test func `Lists only the PDF files as documents`() {
        let viewModel = makeViewModel(
            languages: ["en"],
            recordings: Self.recordings + [
                .make(mimeType: "application/pdf", filename: "slides.pdf", folder: "slides-pdf"),
                .make(mimeType: "video/mp4", filename: "slides.mp4", folder: "slides-h264-hd"),
                .make(mimeType: "application/pdf", filename: "paper.pdf"),
            ])
        #expect(viewModel.documents.map(\.filename) == ["slides.pdf", "paper.pdf"])

        // Another talk has its own documents.
        viewModel.setRecordings(Self.recordings, for: .example)
        #expect(viewModel.documents.isEmpty)
    }

    @Test func `Lists documents when nothing can be played`() {
        let viewModel = makeViewModel(
            languages: ["en"], recordings: [.make(mimeType: "application/pdf", filename: "slides.pdf")])
        #expect(viewModel.options == nil)
        #expect(viewModel.documents.map(\.filename) == ["slides.pdf"])
    }
}

extension TalkViewModel {
    fileprivate func selectFile(_ filename: String) throws {
        select(.languageOption(try #require(options?.languageOptions.first { $0.filename == filename })))
    }
}
