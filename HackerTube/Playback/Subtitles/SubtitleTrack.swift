//
//  SubtitleTrack.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 28/12/2026.
//

import Foundation

/// The cues of one subtitle file.
nonisolated struct SubtitleTrack: Sendable {
    /// ISO 639-2 language code, like `deu`.
    let language: String
    let cues: [SubtitleCue]
}

/// A piece of subtitle text and when it is shown, in milliseconds.
nonisolated struct SubtitleCue: Equatable, Sendable {
    let start: Int
    let end: Int
    let text: String
}
