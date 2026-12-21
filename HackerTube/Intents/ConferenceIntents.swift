//
//  ConferenceIntents.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents
import MediaCCCApi

/// Shows the overview of a conference.
struct OpenConferenceIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Conference"
    static let description = IntentDescription("Shows the talks of a conference in HackerTube.")

    @Parameter(title: "Conference", requestValueDialog: "Which conference?")
    var target: ConferenceEntity

    @Dependency private var client: MediaCCCApiClient
    @Dependency private var coordinator: AppCoordinator

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    func perform() async throws -> some IntentResult {
        // The conference screen needs the full model, which the entity doesn't carry.
        let conference = try await client.conference(acronym: target.id)
        await coordinator.show(conference)
        return .result()
    }
}

/// Plays the talk of a conference that was released last.
struct PlayLatestTalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Latest Talk"
    static let description = IntentDescription("Plays the most recently released talk of a conference.")
    static let openAppWhenRun = true

    @Parameter(title: "Conference", requestValueDialog: "Which conference?")
    var conference: ConferenceEntity

    @Dependency private var client: MediaCCCApiClient
    @Dependency private var coordinator: AppCoordinator

    static var parameterSummary: some ParameterSummary {
        Summary("Play the latest talk from \(\.$conference)")
    }

    func perform() async throws -> some IntentResult {
        let talks = try await client.conference(acronym: conference.id).events ?? []
        let latest = talks.max { lhs, rhs in
            (lhs.releaseDate ?? lhs.date ?? .distantPast) < (rhs.releaseDate ?? rhs.date ?? .distantPast)
        }
        guard let latest else {
            throw IntentError.noTalks(conference: conference.title)
        }
        await coordinator.open(.talk(id: latest.id, action: .play))
        return .result()
    }
}
