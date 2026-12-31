//
//  UserDefaultsKey.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 11/08/2025.
//

import Foundation

enum UserDefaultsKey: String {
    /// The playback speed multiplier.
    /// Type: Float.
    /// Default value: 1x
    case playbackRate = "playbackRate"

    /// When low data mode is on, HackerTube will play standard definition (SD) video instead of HD when possible.
    /// Type: Boolean
    /// Default value: False
    case lowDataModeEnabled = "lowDataModeEnabled"

    /// The default recording quality to select.
    /// Type: Enum ("hd", "sd", "audio")
    /// Default value: "hd"
    case preferredQuality = "preferredQuality"

    /// Language codes, most preferred first. For now, this only has the last language that the user chose while watching
    /// a talk. It is ignored when there are ``arrangedLanguages``.
    /// Type: array of strings
    case preferredLanguages = "preferredLanguages"

    /// Language codes, in the order that the user arranged them in the settings. They replace the system's languages.
    /// The list can be empty. It is absent when the user didn't arrange the languages.
    /// Type: array of strings
    case arrangedLanguages = "arrangedLanguages"
}

extension UserDefaults {
    @objc dynamic var playbackRate: Float {
        get { float(forKey: UserDefaultsKey.playbackRate.rawValue) }
        set { setValue(newValue, forKey: UserDefaultsKey.playbackRate.rawValue) }
    }

    @objc dynamic var lowDataModeEnabled: Bool {
        get { bool(forKey: UserDefaultsKey.lowDataModeEnabled.rawValue) }
        set { setValue(newValue, forKey: UserDefaultsKey.lowDataModeEnabled.rawValue) }
    }
}
