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

    @Test(.timeLimit(.minutes(1))) func `Shows only the slides until another talk is loaded`() async throws {
        let hd = try await Self.videoWithSlides(filename: "hd.mp4")
        let sd = try await Self.videoWithSlides(filename: "sd.mp4")
        await playback.load(talk: .example, recording: hd, autoplay: false)
        try await wait { playback.hasSlidesTrack }
        #expect(enabledVideoTracks == [true, false])

        playback.showsSlidesOnly = true
        #expect(enabledVideoTracks == [false, true])

        // Another file of the same talk, for example in a different quality.
        await playback.load(talk: .example, recording: sd, autoplay: false)
        try await wait { playback.hasSlidesTrack && enabledVideoTracks == [false, true] }

        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "TestData/event-39c3-a-post-american-enshittification-resistant-internet.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .formatted(CustomISO8601DateFormatter())
        let otherTalk = try decoder.decode(Talk.self, from: Data(contentsOf: url))
        await playback.load(talk: otherTalk, recording: hd, autoplay: false)
        #expect(!playback.showsSlidesOnly)
        try await wait { playback.hasSlidesTrack && enabledVideoTracks == [true, false] }
    }

    @Test(.timeLimit(.minutes(1))) func `Recordings without a second video track have no slides`() async throws {
        await playback.load(talk: .example, recording: try Self.silence(filename: "audio.wav"), autoplay: true)
        try await wait { playback.isPlaying }
        #expect(!playback.hasSlidesTrack)
    }

    private var enabledVideoTracks: [Bool] {
        playback.player.currentItem?.tracks.filter { $0.assetTrack?.mediaType == .video }.map(\.isEnabled) ?? []
    }

    /// Creates a local video with two video tracks, of which the second is disabled.
    static func videoWithSlides(filename: String) async throws -> Recording {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(filename)")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let inputs = [true, false].map { isEnabled in
            let input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128,
                ])
            input.marksOutputTrackAsEnabled = isEnabled
            return input
        }
        let adaptors = inputs.map {
            AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: $0, sourcePixelBufferAttributes: nil)
        }
        inputs.forEach(writer.add)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 128, 128, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        for second in 0..<5 {
            for (input, adaptor) in zip(inputs, adaptors) {
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(5))
                }
                adaptor.append(try #require(pixelBuffer), withPresentationTime: CMTime(value: CMTimeValue(second), timescale: 1))
            }
        }
        inputs.forEach { $0.markAsFinished() }
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return recording(filename: filename, url: url)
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
