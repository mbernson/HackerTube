//
//  UserDefaultsKey.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 11/08/2025.
//

import Foundation

enum UserDefaultsKey: String {
    case playbackRate = "playbackRate"
    case preferredQuality = "preferredQuality"
    /// Language codes, most preferred first. For now, this only has the last language that the user chose.
    case preferredLanguages = "preferredLanguages"
}
