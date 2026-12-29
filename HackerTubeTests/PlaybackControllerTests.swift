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
    let unreachable = Self.recording(
        filename: "unreachable.mp4", url: URL(string: "https://127.0.0.1:1/unreachable.mp4")!)

    static func recording(filename: String, url: URL, mimeType: String = "video/mp4") -> Recording {
        Recording(
            size: nil, length: nil, mimeType: mimeType, language: "eng", filename: filename, state: "new",
            folder: "h264-hd", isHighQuality: true, width: nil, height: nil, updatedAt: nil, recordingURL: url,
            url: URL(string: "https://127.0.0.1:1/")!, eventURL: URL(string: "https://127.0.0.1:1/")!,
            conferenceURL: URL(string: "https://127.0.0.1:1/")!)
    }

    /// Creates a local audio recording of a minute of silence.
    static func silence(filename: String) throws -> Recording {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(filename)")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000 * 60))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return recording(filename: filename, url: url, mimeType: "audio/x-wav")
    }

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

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func `Switching recordings keeps the position and whether it plays`(isPlaying: Bool) async throws {
        let first = try Self.silence(filename: "first.wav")
        let second = try Self.silence(filename: "second.wav")
        await playback.load(talk: .example, recording: first, autoplay: true)
        try await wait { playback.isPlaying }
        await playback.player.seek(to: CMTime(seconds: 30, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if !isPlaying {
            playback.pause()
        }
        #expect(playback.isPlaybackRequested == isPlaying)
        let firstItem = playback.player.currentItem

        await playback.load(talk: .example, recording: second, autoplay: playback.isPlaybackRequested)
        #expect(playback.player.currentItem !== firstItem)
        #expect(playback.isPlaybackRequested == isPlaying)
        try await wait { playback.player.currentItem?.status == .readyToPlay }
        if isPlaying {
            try await wait { playback.player.timeControlStatus == .playing }
        } else {
            #expect(playback.player.timeControlStatus == .paused)
        }
        let position = playback.player.currentTime().seconds
        #expect((29...50).contains(position), "Position: \(position)")
    }

    @Test(.timeLimit(.minutes(1))) func `Keeps the options of the talk that is loaded`() async throws {
        let recordings = [try Self.silence(filename: "first.wav"), try Self.silence(filename: "second.wav")]
        let options = try #require(PlaybackOptions(talk: .example, recordings: recordings, preferences: .init()))

        // Nothing is loaded yet, so there is nothing to switch.
        playback.switchOptions(to: options)
        #expect(playback.options == nil)

        await playback.load(options, autoplay: false)
        #expect(playback.options == options)
        #expect(playback.currentRecording == options.selectedRecording)

        var switched = options
        switched.select(.languageOption(recordings[1]))
        playback.switchOptions(to: switched)
        while playback.currentRecording != recordings[1] {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(playback.options == switched)
        #expect(!playback.isPlaybackRequested)
    }

    @Test(.timeLimit(.minutes(1))) func `Switching while loading still starts playback`() async throws {
        let recording = try Self.silence(filename: "playable.wav")
        let loading = Task { await playback.load(talk: .example, recording: unreachable, autoplay: true) }
        while playback.currentRecording == nil {
            await Task.yield()
        }
        #expect(playback.isPlaybackRequested)
        await playback.load(talk: .example, recording: recording, autoplay: playback.isPlaybackRequested)
        await loading.value
        try await wait { playback.isPlaying }
        #expect(playback.currentRecording == recording)
    }

    @Test(.timeLimit(.minutes(1))) func `Switching after a failure continues playback`() async throws {
        await playback.load(talk: .example, recording: unreachable, autoplay: true)
        try await waitForFailure()
        #expect(playback.isPlaybackRequested)
        let recording = try Self.silence(filename: "playable.wav")
        await playback.load(talk: .example, recording: recording, autoplay: playback.isPlaybackRequested)
        try await wait { playback.isPlaying }
        #expect(!playback.didFail)
    }

    private func wait(until condition: () -> Bool) async throws {
        while !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func waitForFailure() async throws {
        while !playback.didFail {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
