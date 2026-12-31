//
//  SettingsView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 02/03/2026.
//

import SwiftUI
import AVKit

struct SettingsView: View {
    @AppStorage(UserDefaultsKey.lowDataModeEnabled.rawValue)
    var lowDataModeEnabled = false

    @AppStorage(UserDefaultsKey.playbackRate.rawValue)
    var playbackRate: Double = 1.0
    @State private var languagePreferences = LanguagePreferences()

    let playbackRates: [Double] = AVPlaybackSpeed.systemDefaultSpeeds.map(\.rate).map(Double.init)

    var body: some View {
        List {
            Section("Playback") {
                #if os(tvOS)
                    // The segmented picker on tvOS doesn't show its label.
                    LabeledContent("Playback speed") {
                        playbackRatePicker
                    }
                #else
                    playbackRatePicker
                #endif

                NavigationLink {
                    LanguageSettingsView(preferences: languagePreferences)
                } label: {
                    LabeledContent(
                        "Languages",
                        value: languagePreferences.languages.map(\.localizedName).joined(separator: ", ")
                    )
                    .lineLimit(1)
                }
            }

            Section {
                Toggle("Low data mode", isOn: $lowDataModeEnabled)
            } header: {
                Text("Streaming")
            } footer: {
                Text("When low data mode is on, HackerTube will play standard definition (SD) video instead of HD when possible.")
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            languagePreferences.reload()
        }
    }

    private var playbackRatePicker: some View {
        Picker("Playback speed", selection: $playbackRate) {
            ForEach(playbackRates, id: \.self) { playbackRate in
                Text("\(playbackRate, format: .number) ×", comment: "Playback rate").tag(playbackRate)
            }
        }
    }
}

#if !os(tvOS)
    /// The settings with their own navigation bar, to present as a sheet.
    struct SettingsSheet: View {
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            NavigationStack {
                SettingsView()
                    .navigationBarTitleDisplayMode(.large)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                dismiss()
                            }
                        }
                    }
            }
        }
    }

    /// Opens the settings sheet, from the main screen of a tab.
    struct SettingsToolbarItem: ToolbarContent {
        @Environment(AppCoordinator.self) private var coordinator

        var body: some ToolbarContent {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") {
                    coordinator.isSettingsPresented = true
                }
            }
        }
    }
#endif

#Preview {
    NavigationStack {
        SettingsView()
    }
}
