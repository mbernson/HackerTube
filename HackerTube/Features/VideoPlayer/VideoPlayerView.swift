//
//  VideoPlayerView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 01/07/2023.
//

import AVKit
import Combine
import SwiftUI

/// Main video player component.
/// We wrap ``AVPlayerViewController`` because it exposes many more APIs than the ``VideoPlayer`` SwiftUI component,
/// for example to support Picture-in-Picture.
struct VideoPlayerView: UIViewControllerRepresentable {
    let playback: PlaybackController

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let playerViewController = AVPlayerViewController()
        // The delegate is owned by the playback controller, so it outlives this view while in Picture in Picture.
        playerViewController.delegate = playback.playerViewControllerDelegate
        playerViewController.modalPresentationStyle = .fullScreen

        #if os(tvOS)
            // Picture in Picture is deliberately disabled on tvOS: talks are mostly slides, which are unreadable in
            // a small window on a TV, and watching on a TV is a single-task activity.
            playerViewController.allowsPictureInPicturePlayback = false
            playerViewController.appliesPreferredDisplayCriteriaAutomatically = true
            playerViewController.transportBarIncludesTitleView = true
        #elseif os(visionOS)
            // visionOS plays full screen, like tvOS, and the coordinator's presentation logic assumes no
            // Picture in Picture there.
            playerViewController.allowsPictureInPicturePlayback = false
        #else
            playerViewController.allowsPictureInPicturePlayback = true
            playerViewController.canStartPictureInPictureAutomaticallyFromInline = true
        #endif

        // The playback speeds don't appear on tvOS unless this is explicitly set.
        playerViewController.speeds = AVPlaybackSpeed.systemDefaultSpeeds

        // Persist the user's chosen playback speed as they change it.
        context.coordinator.observeSelectedSpeed(of: playerViewController)
        // Apply changes to the playback speed that are made in the app's settings.
        context.coordinator.observePlaybackRateSetting()

        return playerViewController
    }

    func updateUIViewController(_ playerViewController: AVPlayerViewController, context: Context) {
        if playerViewController.player !== playback.player {
            playerViewController.player = playback.player
        }

        #if os(tvOS)
        if let options = playback.options,
           let menu = UIMenu.playbackOptions(for: options, onSelect: playback.select) {
            playerViewController.transportBarCustomMenuItems = [menu]
        } else {
            playerViewController.transportBarCustomMenuItems = []
        }
        #endif
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(playback: playback)
    }

    @MainActor
    class Coordinator: NSObject {
        let playback: PlaybackController

        private var selectedSpeedObserver: NSKeyValueObservation?
        private var playbackRateCancellable: AnyCancellable?

        init(playback: PlaybackController) {
            self.playback = playback
        }

        func observePlaybackRateSetting() {
            playbackRateCancellable = UserDefaults.standard.publisher(for: \.playbackRate)
                .receive(on: DispatchQueue.main)
                .sink { [playback] playbackRate in
                    let player = playback.player
                    player.defaultRate = playbackRate
                    // Setting the rate of a paused player would start playback.
                    if player.rate != 0, player.rate != playbackRate {
                        player.rate = playbackRate
                    }
                }
        }

        func observeSelectedSpeed(of playerViewController: AVPlayerViewController) {
            selectedSpeedObserver = playerViewController.observe(\.selectedSpeed, options: [.new]) {
                playerViewController, change in
                if let selectedSpeed = change.newValue.flatMap({ $0 }) {
                    UserDefaults.standard.set(selectedSpeed.rate, forKey: UserDefaultsKey.playbackRate.rawValue)
                }
            }
        }
    }

}
