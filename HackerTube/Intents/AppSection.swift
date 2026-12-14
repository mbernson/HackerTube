//
//  AppSection.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents

/// The top-level sections of the app, as Siri and Shortcuts know them.
///
/// Saved shortcuts store the raw values, so never rename them. Only add new cases.
enum AppSection: String, AppEnum {
    case recent
    case popular
    case conferences
    case search

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Section"

    static let caseDisplayRepresentations: [AppSection: DisplayRepresentation] = [
        .recent: DisplayRepresentation(title: "Recent Talks", image: .init(systemName: "clock")),
        .popular: DisplayRepresentation(title: "Popular Talks", image: .init(systemName: "popcorn")),
        .conferences: DisplayRepresentation(title: "Conferences", image: .init(systemName: "star")),
        .search: DisplayRepresentation(title: "Search", image: .init(systemName: "magnifyingglass")),
    ]

    var tab: AppTab {
        switch self {
        case .recent: .recent
        case .popular: .popular
        case .conferences: .conferences
        case .search: .search
        }
    }
}
