//
//  PlaybackControllerTests.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2026.
//

import AVFoundation
import Foundation
import Testing
import VideoPlayback

@testable import HackerTube
@testable import MediaCCCApi

@MainActor
@Suite struct PlaybackRetryTests {
    let playback = PlaybackController(
        retryPolicy: PlaybackRetryPolicy(delays: [.milliseconds(10), .milliseconds(10)]))

    /// A recording on a port where nothing listens, so connections are refused.
    let unreachable = Recording(
        size: nil, length: nil, mimeType: "video/mp4", language: "eng", filename: "unreachable.mp4", state: "new",
        folder: "h264-hd", isHighQuality: true, width: nil, height: nil, updatedAt: nil,
        recordingURL: URL(string: "https://127.0.0.1:1/unreachable.mp4")!,
        url: URL(string: "https://127.0.0.1:1/")!, eventURL: URL(string: "https://127.0.0.1:1/")!,
        conferenceURL: URL(string: "https://127.0.0.1:1/")!)

    @Test(.timeLimit(.minutes(1))) func `Gives up after the last retry and can be loaded again`() async throws {
        await playback.load(talk: .example, recording: unreachable, autoplay: true)
        try await waitForFailure()
        #expect(playback.retryCount == 2)
        let failedItem = playback.player.currentItem

        await playback.load(talk: .example, recording: unreachable, autoplay: true)
        #expect(playback.player.currentItem !== failedItem)
        try await waitForFailure()
        #expect(playback.retryCount == 2)
    }

    @Test(.timeLimit(.minutes(1))) func `Pausing while a talk is loading keeps it from starting`() async throws {
        let loading = Task {
            await playback.load(talk: .example, recording: unreachable, autoplay: true)
        }
        while playback.currentRecording == nil {
            await Task.yield()
        }
        playback.pause()
        await loading.value

        #expect(playback.player.currentItem != nil)
        #expect(playback.player.timeControlStatus == .paused)
    }

    private func waitForFailure() async throws {
        while !playback.didFail {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
