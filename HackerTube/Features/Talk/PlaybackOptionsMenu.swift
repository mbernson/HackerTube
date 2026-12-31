//
//  PlaybackOptionsMenu.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import MediaCCCApi
import SwiftUI

/// Menu to choose the quality and language in which a talk is played.
///
/// Choices with only one option are left out, except that the languages of a file with multiple audio tracks are shown.
/// Those can be switched in the player. The menu is hidden when there is nothing to choose.
struct PlaybackOptionsMenu: View {
    let options: PlaybackOptions
    /// Whether only the slides are shown, or `nil` if that can't be chosen.
    var slidesOnly: Binding<Bool>?
    /// Called when the user chooses a different quality or language.
    let onSelect: (PlaybackOptions.Choice) -> Void

    var body: some View {
        let qualities = options.qualities
        let languageOptions = options.languageOptions

        if qualities.count > 1 || languageOptions.count > 1 || slidesOnly != nil {
            Menu {
                if let slidesOnly {
                    Toggle("Slides only", isOn: slidesOnly)
                }

                if qualities.count > 1 {
                    PlaybackOptionPicker(
                        "Quality", value: options.selectedQuality.localizedName, selection: selectedQuality
                    ) {
                        ForEach(qualities, id: \.self) { quality in
                            Text(quality.localizedName).tag(quality)
                        }
                    }
                }

                if languageOptions.count > 1 {
                    PlaybackOptionPicker(
                        "Language", value: options.selectedRecording.localizedLanguages,
                        selection: selectedLanguageOption
                    ) {
                        ForEach(languageOptions) { recording in
                            Text(recording.localizedLanguages ?? "").tag(recording)
                        }
                    }
                } else if let recording = languageOptions.first, recording.languages.count > 1 {
                    Section("Language") {
                        Text(recording.localizedLanguages ?? "")
                    }
                }
            } label: {
                #if os(tvOS) || os(visionOS)
                Text(summary)
                    .frame(maxWidth: .infinity)
                #else
                Label("Playback options", systemImage: "ellipsis")
                #endif
            }
            .accessibilityLabel("Playback options")
            .accessibilityValue(summary)
            .accessibilityIdentifier("PlaybackOptions")
        }
    }

    /// The current choices, e.g. "HD · German" or "HD · Multi-language".
    private var summary: String {
        [options.selectedQuality.localizedName, options.selectedRecording.localizedLanguagesSummary]
            .compactMap(\.self)
            .joined(separator: " · ")
    }

    private var selectedQuality: Binding<RecordingQuality?> {
        Binding {
            options.selectedQuality
        } set: { quality in
            guard let quality, quality != options.selectedQuality else { return }
            onSelect(.quality(quality))
        }
    }

    private var selectedLanguageOption: Binding<Recording?> {
        Binding {
            options.selectedRecording
        } set: { recording in
            guard let recording, recording != options.selectedRecording else { return }
            onSelect(.languageOption(recording))
        }
    }
}

/// Shows the options directly in the menu on tvOS and visionOS, and in a submenu with the current value elsewhere.
private struct PlaybackOptionPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    let value: String?
    @Binding var selection: Value?
    @ViewBuilder let options: Options

    init(
        _ title: LocalizedStringKey, value: String?, selection: Binding<Value?>,
        @ViewBuilder options: () -> Options
    ) {
        self.title = title
        self.value = value
        self._selection = selection
        self.options = options()
    }

    var body: some View {
        #if os(tvOS) || os(visionOS)
        picker
        #else
        Menu {
            picker.labelsHidden()
        } label: {
            Text(title)
            Text(value ?? "")
        }
        #endif
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            options
        }
        .pickerStyle(.inline)
    }
}
