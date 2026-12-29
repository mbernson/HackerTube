//
//  TalkVideoPlayerView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 24/07/2026.
//

import SwiftUI
import MediaCCCApi

/// The inline video player at the top of a talk's detail screen.
///
/// Only the talk that is currently loaded in the shared player shows the video. Other talks show their
/// thumbnail with a play button, for example while a talk that starts by itself is still loading. The play button
/// also returns when playback failed, to try again.
struct TalkVideoPlayerView: View {
    let talk: Talk
    /// What to play, or `nil` when that isn't known yet.
    let options: PlaybackOptions?
    var aspectRatio: CGFloat = 16 / 9
    @Environment(PlaybackController.self) private var playback
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        Group {
            if playback.currentTalk?.id == talk.id && !playback.didFail {
                TalkPlayerView(talk: talk)
            } else {
                Button {
                    if let options {
                        coordinator.play(options)
                    }
                } label: {
                    TalkThumbnail(talk: talk)
                        .overlay {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 64))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.5))
                        }
                }
                .buttonStyle(.plain)
                .disabled(options == nil)
                .accessibilityLabel("Play")
            }
        }
        // Letterbox the thumbnail or video, but don't let the color extend into the safe area under the navigation bar.
        .background(.black, ignoresSafeAreaEdges: [])
        .aspectRatio(aspectRatio, contentMode: .fit)
    }
}

#Preview {
    let playback = PlaybackController()
    TalkVideoPlayerView(talk: .example, options: PlaybackOptions(talk: .example, recordings: [.example], preferences: .init()))
        .environment(playback)
        .environment(AppCoordinator(playback: playback))
}
