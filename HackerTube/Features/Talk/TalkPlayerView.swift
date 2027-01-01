//
//  TalkPlayerView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 30/07/2022.
//

import MediaCCCApi
import SwiftUI

/// Shows the app-wide shared player. What it plays is controlled by the ``PlaybackController``.
struct TalkPlayerView: View {
    /// The talk this view is shown for, or `nil` when it shows whatever is playing (the full-screen player on tvOS and visionOS).
    var talk: Talk? = nil

    @Environment(PlaybackController.self) private var playback

    var body: some View {
        VideoPlayerView(playback: playback)
            .accessibilityIdentifier("Video")
            .onDisappear {
                // Keep playing when the video continues in Picture in Picture or full screen (which covers this
                // view, so it disappears), or when the shared player has already moved on to another talk (that is
                // why this view is being removed).
                let showsCurrentTalk = talk == nil || playback.currentTalk?.id == talk?.id
                if showsCurrentTalk && !playback.isPictureInPictureActive && !playback.isFullScreenActive {
                    playback.pause()
                }
            }
    }
}

#Preview {
    let playback = PlaybackController()
    TalkPlayerView()
        .environment(playback)
        .environment(AppCoordinator(playback: playback))
}
