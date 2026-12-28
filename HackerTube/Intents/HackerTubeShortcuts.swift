//
//  HackerTubeShortcuts.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents

/// The shortcuts that work with Siri and Spotlight without any setup.
///
/// People learn these phrases by heart, so never reword or remove a shipped phrase. Only add new ones. The Dutch and
/// German phrases are in AppShortcuts.xcstrings.
struct HackerTubeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayTalkIntent(),
            phrases: [
                "Play a talk in \(.applicationName)",
                "Watch a talk in \(.applicationName)",
            ],
            shortTitle: "Play Talk",
            systemImageName: "play.rectangle"
        )
        AppShortcut(
            intent: PlayLatestTalkIntent(),
            phrases: [
                "Play the latest talk from \(\.$conference) in \(.applicationName)",
                "Watch the latest talk from \(\.$conference) in \(.applicationName)",
            ],
            shortTitle: "Play Latest Talk",
            systemImageName: "sparkles.tv"
        )
        AppShortcut(
            intent: OpenConferenceIntent(),
            phrases: [
                "Show \(\.$target) in \(.applicationName)",
                "Open \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Open Conference",
            systemImageName: "star"
        )
        AppShortcut(
            intent: OpenSectionIntent(),
            phrases: [
                "Show \(\.$section) in \(.applicationName)",
                "Open \(\.$section) in \(.applicationName)",
            ],
            shortTitle: "Open Section",
            systemImageName: "square.grid.2x2"
        )
    }
}
