//
//  LanguageSettingsView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import SwiftUI

/// Lets the user arrange the languages in which talks are played.
struct LanguageSettingsView: View {
    let preferences: LanguagePreferences

    var body: some View {
        List {
            Section {
                ForEach(preferences.languages, id: \.self) { language in
                    LanguageSettingsRow(language: language, preferences: preferences)
                }
                #if !os(tvOS)
                    .onMove(perform: preferences.move)
                    .onDelete(perform: preferences.remove)
                #endif

                Menu {
                    ForEach(preferences.availableLanguages, id: \.self) { language in
                        Button(language.localizedName) {
                            withAnimation { preferences.add(language) }
                        }
                    }
                } label: {
                    // Make the whole row respond to taps.
                    Label("Add language", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
            } footer: {
                footer
            }

            if preferences.source != .system {
                Section {
                    Button("Use system languages") {
                        withAnimation { preferences.reset() }
                    }
                }
            }
        }
        .navigationTitle("Languages")
        #if !os(tvOS)
            // Always show the controls to move and remove languages, because that is all this screen is for.
            .environment(\.editMode, .constant(.active))
        #endif
        .onAppear {
            preferences.reload()
        }
    }

    private var footer: Text {
        switch preferences.source {
        case .system:
            Text("Talks are played in their original language if it is in this list, or else in the first of these languages that is available. Change the list to always follow its order.")
        case .lastChosen:
            Text("Talks are played in the language that you chose last, if it is available. Otherwise, they are played in their original language if it is in this list. Change the list to always follow its order.")
        case .arranged:
            Text("Talks are played in the first of these languages that is available, or else in their original language. Many translations are live interpretations.")
        }
    }
}

private struct LanguageSettingsRow: View {
    let language: Locale.LanguageCode
    let preferences: LanguagePreferences

    var body: some View {
#if os(tvOS)
    // Lists can't be edited with the remote.
    let index = preferences.languages.firstIndex(of: language) ?? 0
    Menu {
        if index > 0 {
            Button("Move up", systemImage: "arrow.up") {
                withAnimation { preferences.move(fromOffsets: [index], toOffset: index - 1) }
            }
        }
        if index < preferences.languages.count - 1 {
            Button("Move down", systemImage: "arrow.down") {
                withAnimation { preferences.move(fromOffsets: [index], toOffset: index + 2) }
            }
        }
        Button("Remove", systemImage: "trash", role: .destructive) {
            withAnimation { preferences.remove(atOffsets: [index]) }
        }
    } label: {
        Text(language.localizedName)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
#else
    Text(language.localizedName)
#endif
    }
}

#Preview {
    @Previewable @State var preferences = LanguagePreferences()
    NavigationStack {
        LanguageSettingsView(preferences: preferences)
    }
}
