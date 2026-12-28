//
//  HackerTubeAppDelegate.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 11/08/2025.
//

import AppIntents
import AVFAudio
import MediaCCCApi
import UIKit
import os.log

class HackerTubeAppDelegate: NSObject, UIApplicationDelegate {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "HackerTubeAppDelegate")

    var apiService: ApiService!
    var playbackController: PlaybackController!
    var coordinator: AppCoordinator!

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        registerDefaultSettings()
        configureAudioSession()

        let apiClient = MediaCCCApiClient()
        let playbackController = PlaybackController()
        let coordinator = AppCoordinator(playback: playbackController)
        playbackController.onRestoreUserInterface = { [weak coordinator] talk, recording in
            await coordinator?.restore(talk: talk, recording: recording)
        }
        let apiService = ApiService(client: apiClient)

        self.apiService = apiService
        self.playbackController = playbackController
        self.coordinator = coordinator

        // Siri can launch the app straight into an intent, before any view appears, so register here.
        AppDependencyManager.shared.add(dependency: apiClient)
        AppDependencyManager.shared.add(dependency: coordinator)

        // The conferences that phrases can name come from the API, and change as new ones are released.
        HackerTubeShortcuts.updateAppShortcutParameters()

        return true
    }

    /// Registers the default ``UserDefaults`` values.
    private func registerDefaultSettings() {
        UserDefaults.standard.register(defaults: [
            UserDefaultsKey.playbackRate.rawValue : 1.0 as Float,
        ])
    }

    /// Configures the ``AVAudioSession``.
    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
        } catch {
            logger.error("Failed to configure audio session: \(error)")
        }
    }
}
