//
//  UIMenu+PlaybackOptions.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import SwiftUI
import UIKit

extension UIMenu {
    /// The same choices as provided by ``PlaybackOptionsMenu``, for use in the transport bar of the tvOS player.
    ///
    /// Choices with only one option are left out. The player has its own menu for the audio tracks of a file.
    /// - Parameter slidesOnly: Whether only the slides are shown, or `nil` if that can't be chosen.
    /// - Parameter onSelect: Called when the user chooses a different quality or language.
    /// - Returns: The menu, or `nil` when there is nothing to choose.
    static func playbackOptions(
        for options: PlaybackOptions,
        slidesOnly: Binding<Bool>? = nil,
        onSelect: @escaping (PlaybackOptions.Choice) -> Void
    ) -> UIMenu? {
        let slidesSection = slidesOnly.map { slidesOnly in
            UIMenu(
                title: "Video",
                options: .displayInline, children: [
                    UIAction(
                        title: String(localized: "Slides only"), state: slidesOnly.wrappedValue ? .on : .off
                    ) { action in
                        slidesOnly.wrappedValue.toggle()
                    }
                ]
            )
        }
        let sections = [
            slidesSection,
            section(
                title: String(localized: "Quality"),
                options: options.qualities,
                selected: options.selectedQuality,
                name: \.localizedName
            ) { quality in
                onSelect(.quality(quality))
            },
            section(
                title: String(localized: "Language"),
                options: options.languageOptions,
                selected: options.selectedRecording,
                name: { $0.localizedLanguages ?? "" }
            ) { recording in
                onSelect(.languageOption(recording))
            },
        ].compactMap(\.self)

        guard !sections.isEmpty else { return nil }
        return UIMenu(
            title: String(localized: "Playback options"),
            image: UIImage(systemName: "gearshape"),
            children: sections
        )
    }

    private static func section<Option: Equatable>(
        title: String,
        options: [Option],
        selected: Option?,
        name: (Option) -> String,
        onSelect: @escaping (Option) -> Void
    ) -> UIMenu? {
        guard options.count > 1 else { return nil }
        let actions = options.map { option in
            UIAction(title: name(option), state: option == selected ? .on : .off) { action in
                guard option != selected else { return }
                onSelect(option)
            }
        }
        return UIMenu(
            title: title,
            options: [.displayInline, .singleSelection],
            children: actions
        )
    }
}
