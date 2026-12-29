//
//  PlaybackOptions.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import Foundation
import MediaCCCApi

/// The recordings of a talk that can be played, and which of those is selected.
///
/// Both a talk's own screen and the player have one. They are separate values, so each has to be told about changes in
/// the other.
struct PlaybackOptions: Equatable {
    /// Something that the user can choose in a menu.
    enum Choice {
        case quality(RecordingQuality)
        /// One of the ``PlaybackOptions/languageOptions``.
        case languageOption(Recording)
    }

    let talk: Talk
    /// The recordings that can be chosen, best quality first.
    let recordings: [Recording]
    /// The preferences and circumstances to use when a choice leaves the language open.
    var preferences: PlaybackPreferences
    private(set) var selectedRecording: Recording
    /// The language to play, which is one of the selected recording's languages. It is `nil` when those are unknown.
    var selectedLanguage: Locale.LanguageCode?

    private var recordingChooser: RecordingChooser { RecordingChooser() }

    /// Selects the recording and language to start with.
    /// - Returns: `nil` if the talk has no recordings that can be played.
    init?(talk: Talk, recordings allRecordings: [Recording], preferences: PlaybackPreferences) {
        let chooser = RecordingChooser()
        let candidates = chooser.candidates(from: allRecordings)
        guard
            let choice = chooser.choose(
                from: candidates, originalLanguage: talk.originalLanguageCode, preferences: preferences)
        else { return nil }
        self.talk = talk
        self.recordings = candidates
        self.preferences = preferences
        selectedRecording = choice.recording
        selectedLanguage = choice.language
    }

    var selectedQuality: RecordingQuality {
        selectedRecording.quality
    }

    var qualities: [RecordingQuality] {
        recordingChooser.qualities(in: recordings)
    }

    /// The files to choose from in the selected quality, to hear another language.
    var languageOptions: [Recording] {
        recordingChooser.languageOptions(
            in: recordings, quality: selectedQuality, originalLanguage: talk.originalLanguageCode)
    }

    mutating func select(_ choice: Choice) {
        switch choice {
        case .quality(let quality): selectQuality(quality)
        case .languageOption(let recording): selectLanguageOption(recording)
        }
    }

    /// Selects a quality, keeping the selected language if it is available in that quality.
    private mutating func selectQuality(_ quality: RecordingQuality) {
        if let selectedLanguage,
            let recording = recordingChooser.recording(in: recordings, quality: quality, language: selectedLanguage)
        {
            selectedRecording = recording
        } else if let choice = recordingChooser.choose(
            from: recordings, quality: quality, originalLanguage: talk.originalLanguageCode, preferences: preferences)
        {
            selectedRecording = choice.recording
            selectedLanguage = choice.language
        }
    }

    /// Selects one of the ``languageOptions``, keeping the selected language if the file has it.
    private mutating func selectLanguageOption(_ recording: Recording) {
        selectedRecording = recording
        if let selectedLanguage, recording.languages.contains(selectedLanguage) { return }
        selectedLanguage = recordingChooser.preferredLanguage(
            from: recording.languages, originalLanguage: talk.originalLanguageCode, preferences: preferences)
    }
}
