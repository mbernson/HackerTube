//
//  TalkIntents.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents

/// Shows a talk's detail screen.
struct OpenTalkIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Talk"
    static let description = IntentDescription("Shows a talk in HackerTube.")

    @Parameter(title: "Talk")
    var target: TalkEntity

    @Dependency private var coordinator: AppCoordinator

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    func perform() async throws -> some IntentResult {
        await coordinator.open(.talk(id: target.id, action: .open))
        return .result()
    }
}

/// Shows a talk's detail screen and starts playing it.
struct PlayTalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Talk"
    static let description = IntentDescription("Plays a talk in HackerTube.")
    static let openAppWhenRun = true

    @Parameter(title: "Talk", requestValueDialog: "Which talk?")
    var talk: TalkEntity

    @Dependency private var coordinator: AppCoordinator

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$talk)")
    }

    init() {}

    init(talk: TalkEntity) {
        self.talk = talk
    }

    func perform() async throws -> some IntentResult {
        await coordinator.open(.talk(id: talk.id, action: .play))
        return .result()
    }
}
