//
//  RecordingChooser.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 13/01/2026.
//

import AVFoundation
import Foundation
import MediaCCCApi

struct RecordingChooser {
    let preferredLanguages: [Locale]

    init(preferredLanguages: [Locale] = {
        if #available(iOS 26, tvOS 26, macOS 26, *) {
            return Locale.preferredLocales
        } else {
            return Locale.preferredLanguages.map(Locale.init(identifier:))
        }
    }()) {
        self.preferredLanguages = preferredLanguages
    }

    /// Checks whether the app on the current OS can play back the given recording.
    func canPlay(recording: Recording) -> Bool {
        let mimeType = recording.mimeType

        // Ignore any files that are attachments (talk slides) etc.
        if mimeType.starts(with: "application") {
            return false
        }

        // Subtitle file, this cannot be played back
        if mimeType.starts(with: "text") {
            return false
        }

        return AVURLAsset.isPlayableExtendedMIMEType(mimeType)
    }

    /// Selects the best recording to be played, based on the parameters and user preferences.
    ///
    /// The criteria are, from most to least important: audio or video, quality, language.
    /// When recordings are equally suitable, the first one in the list is chosen.
    func choosePreferredRecording(
        from recordings: [Recording],
        prefersHighQuality: Bool,
        prefersAudio: Bool
    ) -> Recording? {
        return recordings
            // Remove everything that's not playable
            .filter(canPlay)
            .min { lhs, rhs in
                // Media type goes first, because audio is usually not marked as high quality
                if lhs.isAudio != rhs.isAudio {
                    return lhs.isAudio == prefersAudio
                }
                if lhs.isHighQuality != rhs.isHighQuality {
                    return lhs.isHighQuality == prefersHighQuality
                }
                let (lhsMatchCount, lhsFirstMatch) = languageScore(for: lhs)
                let (rhsMatchCount, rhsFirstMatch) = languageScore(for: rhs)
                if lhsMatchCount != rhsMatchCount {
                    return lhsMatchCount > rhsMatchCount
                }
                return lhsFirstMatch < rhsFirstMatch
            }
    }

    /// Returns the number of preferred languages in the recording, and the position of the most preferred one.
    private func languageScore(for recording: Recording) -> (Int, Int) {
        let preferredCodes = preferredLanguages.compactMap { $0.language.languageCode }
        // Normalize ISO 639-2 codes (e.g. "eng") to BCP-47 (e.g. "en") via Locale
        let recordingCodes = recording.language
            .split(separator: "-")
            .compactMap { Locale(identifier: String($0)).language.languageCode }
        let matchCount = recordingCodes.filter { preferredCodes.contains($0) }.count
        let firstMatchIndex = preferredCodes.firstIndex { recordingCodes.contains($0) } ?? Int.max
        return (matchCount, firstMatchIndex)
    }
}
