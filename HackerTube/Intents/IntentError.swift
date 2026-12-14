//
//  IntentError.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import Foundation

/// Failures that Siri and Shortcuts show to the user as they are. They only show a generic message for errors that
/// aren't `CustomLocalizedStringResourceConvertible`.
enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case noTalks(conference: String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noTalks(let conference):
            "\(conference) has no talks yet."
        }
    }
}
