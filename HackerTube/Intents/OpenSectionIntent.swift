//
//  OpenSectionIntent.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents

/// Switches to one of the app's top-level sections, such as the popular talks.
struct OpenSectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Section"
    static let description = IntentDescription("Shows recent talks, popular talks, conferences or search in HackerTube.")
    static let openAppWhenRun = true

    @Parameter(title: "Section")
    var section: AppSection

    @Dependency private var coordinator: AppCoordinator

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$section)")
    }

    func perform() async throws -> some IntentResult {
        await coordinator.select(section.tab)
        return .result()
    }
}
