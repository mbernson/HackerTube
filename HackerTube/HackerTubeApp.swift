//
//  HackerTubeApp.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/07/2022.
//

import AppIntents
import MediaCCCApi
import SwiftUI

@main
struct HackerTubeApp: App {
    @UIApplicationDelegateAdaptor var appDelegate: HackerTubeAppDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appDelegate.apiService)
                .environment(appDelegate.playbackController)
                .environment(appDelegate.coordinator)
        }
    }
}
