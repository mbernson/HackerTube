//
//  RecordingQuality.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import Foundation
import MediaCCCApi

/// The quality in which a talk can be played, best first.
enum RecordingQuality: String, CaseIterable {
    case hd, sd, audio

    var localizedName: String {
        switch self {
        case .hd: "HD"
        case .sd: "SD"
        case .audio: String(localized: "Audio only", comment: "Option to play only the audio of a talk.")
        }
    }
}

extension Recording {
    var quality: RecordingQuality {
        if isAudio {
            .audio
        } else if isHighQuality {
            .hd
        } else {
            .sd
        }
    }

    /// The languages of the audio tracks. Recordings can have multiple, e.g. "eng-deu-fra".
    var languages: [Locale.LanguageCode] {
        language.split(separator: "-").compactMap { Locale.LanguageCode(apiCode: String($0)) }
    }

    /// Names the languages, e.g. "German" or "Multi-language (German, English)". It is `nil` when they are unknown.
    var localizedLanguages: String? {
        guard languages.count > 1 else { return languages.first?.localizedName }
        let names = languages.map(\.localizedName).joined(separator: ", ")
        return String(
            localized: "Multi-language (\(names))",
            comment: "Option to play a file that has audio tracks in multiple languages, which are listed.")
    }

    /// Like ``localizedLanguages``, but without listing multiple languages.
    var localizedLanguagesSummary: String? {
        guard languages.count > 1 else { return languages.first?.localizedName }
        return String(
            localized: "Multi-language", comment: "Describes a file that has audio tracks in multiple languages.")
    }
}

extension Talk {
    var originalLanguageCode: Locale.LanguageCode? {
        // Bilingual talks have multiple languages, e.g. "deu-eng".
        originalLanguage?.split(separator: "-").first.flatMap { Locale.LanguageCode(apiCode: String($0)) }
    }
}

extension Locale.LanguageCode {
    /// Normalizes the ISO 639-2 codes of the API (e.g. "eng") to BCP-47 (e.g. "en"), like the system uses.
    init?(apiCode: String) {
        guard let code = Locale(identifier: apiCode).language.languageCode else { return nil }
        self = code
    }

    var localizedName: String {
        Locale.current.localizedString(forLanguageCode: identifier) ?? identifier
    }
}
