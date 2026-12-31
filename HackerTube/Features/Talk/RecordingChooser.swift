//
//  RecordingChooser.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 13/01/2026.
//

import AVFoundation
import Foundation
import MediaCCCApi

/// Decides which of a talk's recordings to play.
/// The rules are explained in `docs/recording-selection.md`.
struct RecordingChooser {
    struct Choice: Equatable {
        let recording: Recording
        /// The language to play, which is one of the recording's languages. It is `nil` when those are unknown.
        let language: Locale.LanguageCode?
    }

    /// Checks whether the app on the current OS can play back the given recording.
    func canPlay(recording: Recording) -> Bool {
        // Other types, such as subtitles and slides, may be supported by the system but can't be played by themselves.
        guard recording.isVideo || recording.isAudio else { return false }
        return AVURLAsset.isPlayableExtendedMIMEType(recording.mimeType)
    }

    /// The recordings to choose from, best quality first and otherwise in the original order.
    ///
    /// Videos of only the slides are left out, unless there is no other video.
    func candidates(from recordings: [Recording]) -> [Recording] {
        let playable = recordings.filter(canPlay)
        let hasNormalVideo = playable.contains { $0.isVideo && !$0.isSlides }
        let candidates = playable.filter { !($0.isVideo && $0.isSlides && hasNormalVideo) }
        return RecordingQuality.allCases.flatMap { quality in
            candidates.filter { $0.quality == quality }
        }
    }

    // MARK: Choosing

    /// Chooses what to play when a talk is opened.
    func choose(
        from candidates: [Recording], originalLanguage: Locale.LanguageCode?,
        preferences: PlaybackPreferences
    ) -> Choice? {
        if let choice = chooseByLanguage(
            from: candidates, originalLanguage: originalLanguage, preferences: preferences)
        {
            return choice
        }
        // When the preferred quality isn't available, `allCases` makes this prefer any video over audio.
        for quality in [preferences.initialQuality] + RecordingQuality.allCases {
            if let choice = choose(
                from: candidates, quality: quality, originalLanguage: originalLanguage, preferences: preferences)
            {
                return choice
            }
        }
        return nil
    }

    /// Chooses the best language in any video quality, if the user arranged the languages.
    ///
    /// This doesn't use more data than the user asked for, and doesn't play audio only to get a language.
    private func chooseByLanguage(
        from candidates: [Recording], originalLanguage: Locale.LanguageCode?, preferences: PlaybackPreferences
    ) -> Choice? {
        guard preferences.hasArrangedLanguages, !preferences.isDataConstrained, preferences.initialQuality != .audio
        else { return nil }
        let videos = candidates.filter { $0.quality != .audio }
        guard
            let language = preferredLanguage(
                from: languages(in: videos), originalLanguage: originalLanguage, preferences: preferences)
        else { return nil }
        for quality in [preferences.initialQuality] + RecordingQuality.allCases {
            if let recording = recording(in: videos, quality: quality, language: language) {
                return Choice(recording: recording, language: language)
            }
        }
        return nil
    }

    /// Chooses the best language in the given quality.
    func choose(
        from candidates: [Recording], quality: RecordingQuality, originalLanguage: Locale.LanguageCode?,
        preferences: PlaybackPreferences
    ) -> Choice? {
        let available = languages(in: candidates.filter { $0.quality == quality })
        let language = preferredLanguage(
            from: available, originalLanguage: originalLanguage, preferences: preferences)
        return recording(in: candidates, quality: quality, language: language)
            .map { Choice(recording: $0, language: language) }
    }

    /// Finds the recording with the given quality and language.
    ///
    /// Recordings with multiple languages are preferred, because the audio track can be switched during playback.
    func recording(
        in candidates: [Recording], quality: RecordingQuality, language: Locale.LanguageCode?
    ) -> Recording? {
        candidates
            .filter { $0.quality == quality && (language.map($0.languages.contains) ?? true) }
            .min { $0.languages.count > $1.languages.count }
    }

    /// Chooses the language to start with, from the languages that are available.
    func preferredLanguage(
        from available: [Locale.LanguageCode], originalLanguage: Locale.LanguageCode?,
        preferences: PlaybackPreferences
    ) -> Locale.LanguageCode? {
        var wanted = preferences.chosenLanguages
        // A live translation is only useful to someone who doesn't understand the original.
        if let originalLanguage, preferences.deviceLanguages.contains(originalLanguage) {
            wanted.append(originalLanguage)
        }
        wanted += preferences.deviceLanguages
        if let originalLanguage {
            wanted.append(originalLanguage)
        }
        return wanted.first(where: available.contains) ?? available.first
    }

    // MARK: Options

    /// The qualities that the recordings are available in, best first.
    func qualities(in candidates: [Recording]) -> [RecordingQuality] {
        RecordingQuality.allCases.filter { quality in
            candidates.contains { $0.quality == quality }
        }
    }

    /// The files to choose from in the given quality, to hear another language.
    ///
    /// Files that only have languages that are in another file too are left out, because the player itself can switch
    /// between the audio tracks of a file. Files with the original language come first.
    func languageOptions(
        in candidates: [Recording], quality: RecordingQuality, originalLanguage: Locale.LanguageCode?
    ) -> [Recording] {
        let files = candidates.filter { $0.quality == quality && !$0.languages.isEmpty }
            .map { (recording: $0, languages: Set($0.languages)) }
        let options = files.enumerated().filter { index, file in
            !files.enumerated().contains { otherIndex, other in
                file.languages.isStrictSubset(of: other.languages)
                    || (file.languages == other.languages && otherIndex < index)
            }
        }.map(\.element.recording)
        let isOriginal = { (recording: Recording) in originalLanguage.map(recording.languages.contains) ?? false }
        return options.filter(isOriginal) + options.filter { !isOriginal($0) }
    }

    /// The languages that the recordings are available in, in order of appearance.
    private func languages(in candidates: [Recording]) -> [Locale.LanguageCode] {
        candidates.flatMap(\.languages).reduce(into: []) { result, language in
            if !result.contains(language) {
                result.append(language)
            }
        }
    }
}
