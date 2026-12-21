//
//  PlaybackController.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2023.
//

import AVKit
import MediaCCCApi
import Foundation
import os.log

/// Controls video playback app-wide.
///
/// There is only ever one `AVPlayer` at a time, so starting a new talk replaces whatever was playing before,
/// including a talk that is playing in Picture in Picture.
@Observable
@MainActor
final class PlaybackController {
    let player = AVPlayer()

    private(set) var currentTalk: Talk?
    private(set) var currentRecording: Recording?

    private(set) var isPlaying = false {
        didSet {
            // Keep the display awake while playback is in progress, regardless of which view is on screen.
            UIApplication.shared.isIdleTimerDisabled = isPlaying
            playbackDidChange()
        }
    }

    private(set) var isPictureInPictureActive = false

    /// The delegate shared by every `AVPlayerViewController` that shows ``player``.
    @ObservationIgnored
    let playerViewControllerDelegate = PlayerViewControllerDelegate()

    /// The player view controller that is currently shown in Picture in Picture, if any.
    @ObservationIgnored
    private weak var pictureInPictureViewController: AVPlayerViewController?

    /// Called when the user asks to return from Picture in Picture to the full player UI.
    @ObservationIgnored
    var onRestoreUserInterface: (@MainActor (Talk, Recording) async -> Void)?

    @ObservationIgnored
    private let factory = TalkMetadataFactory()

    @ObservationIgnored
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "PlaybackController")

    @ObservationIgnored
    private let diagnostics: PlaybackDiagnostics

    @ObservationIgnored
    private var timeControlObserver: NSKeyValueObservation?

    @ObservationIgnored
    private let watchActivity = WatchActivity()

    /// Where to start the next talk that is loaded, when it was continued from another device.
    @ObservationIgnored
    private var pendingResume: WatchActivityPayload?

    @ObservationIgnored
    private var timeJumpObserver: (any NSObjectProtocol)?

    @ObservationIgnored
    private var periodicTimeObserver: Any?

    init() {
        diagnostics = PlaybackDiagnostics(player: player)
        playerViewControllerDelegate.playback = self
        timeControlObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) {
            [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
            Task { @MainActor [weak self] in
                self?.isPlaying = playing
            }
        }
        // The shared player is the only one in the app, so every jump is a seek in it.
        timeJumpObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.timeJumpedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.playbackDidChange() }
        }
        // Keeps the activity's position fresh during long stretches of uninterrupted playback, without saving
        // it on every tick.
        periodicTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 30, preferredTimescale: 1), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.playbackDidChange() }
        }
    }

    /// Loads a recording into the shared player, replacing the current item.
    ///
    /// Does nothing if the recording is already loaded, apart from starting playback when requested.
    func load(talk: Talk, recording: Recording, autoplay: Bool) async {
        let resumePosition = takeResumePosition(for: talk)
        logger.notice(
            """
            Load talk \(talk.id, privacy: .public), recording: \(recording.filename, privacy: .public), \
            mime type: \(recording.mimeType, privacy: .public), autoplay: \(autoplay), \
            already loaded: \(recording == self.currentRecording), \
            resume position: \(resumePosition ?? 0)
            """)
        if recording != currentRecording {
            // A different talk replaces the one in Picture in Picture. Close the PiP window, so the new talk only
            // plays in the view that started it instead of in both places at once.
            stopPictureInPicture()
            await prepareForPlayback(recording: recording, talk: talk)
            // Another talk may have been loaded meanwhile, and the position doesn't apply to that one.
            if let resumePosition, currentRecording == recording {
                await seek(to: resumePosition)
            }
            if !autoplay {
                await preroll()
            }
        } else if let resumePosition {
            await seek(to: resumePosition)
        }
        if autoplay {
            if currentRecording != recording {
                logger.warning(
                    "Starting playback for \(recording.filename, privacy: .public), but another recording was loaded meanwhile"
                )
            }
            play()
        }
    }

    func prepareForPlayback(recording: Recording, talk: Talk) async {
        // Claim the slot before suspending, so a concurrent load for the same recording is skipped.
        currentTalk = talk
        currentRecording = recording
        diagnostics.playbackRequestEnded()
        let start = ContinuousClock.now

        player.defaultRate = UserDefaults.standard.float(forKey: UserDefaultsKey.playbackRate.rawValue)

        var metadata = factory.createMetadataItems(for: recording, talk: talk)

        // Fetch the poster artwork up front so the complete metadata set,
        // including artwork, is attached in a single assignment before the
        // item is enqueued for playback.
        if let imageURL = talk.posterURL ?? talk.thumbURL,
            let posterImageData = try? await factory.fetchImageData(forURL: imageURL),
            let posterImageMetadata = factory.createArtworkMetadataItem(imageData: posterImageData)
        {
            metadata.append(posterImageMetadata)
        }

        // Another talk may have been loaded while the artwork was being fetched.
        guard currentRecording == recording else {
            logger.notice(
                "Abandoned loading \(recording.filename, privacy: .public), another recording was loaded meanwhile")
            return
        }

        let playerItem = AVPlayerItem(url: recording.recordingURL)
        playerItem.externalMetadata = metadata
        diagnostics.observe(playerItem, recording: recording)

        player.replaceCurrentItem(with: playerItem)
        watchActivity.begin(talk: talk)
        logger.notice(
            """
            Preparing playback of recording: \(recording.recordingURL.absoluteString, privacy: .public), \
            metadata and artwork took \(start.duration(to: .now), privacy: .public)
            """)
    }

    func preroll() async {
        // Wait for the player to become ready before prerolling.
        let ready = await waitUntilReadyToPlay()
        guard ready else {
            logger.warning("Player failed to become ready for preroll")
            return
        }
        if await player.preroll(atRate: 1.0) {
            logger.debug("Preroll success")
        } else {
            logger.warning("Preroll failed")
        }
    }

    private func waitUntilReadyToPlay() async -> Bool {
        var observation: NSKeyValueObservation?
        defer { observation?.invalidate() }

        return await withCheckedContinuation { continuation in
            observation = player.observe(\.status, options: [.initial, .new]) { player, _ in
                if player.status == .readyToPlay {
                    continuation.resume(returning: true)
                } else if player.status == .failed {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    func play() {
        diagnostics.playbackRequested()
        player.play()
    }

    private func seek(to position: TimeInterval) async {
        guard await waitUntilReadyToPlay() else {
            logger.warning("Player failed to become ready for seek to \(position)")
            return
        }
        let finished = await player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        logger.notice("Seek to \(position) finished: \(finished)")
    }

    // MARK: Watch activity

    /// Makes the next load of the given talk start where it was left on another device.
    func resume(_ payload: WatchActivityPayload) {
        pendingResume = payload
    }

    private func takeResumePosition(for talk: Talk) -> TimeInterval? {
        defer { pendingResume = nil }
        guard let pendingResume, pendingResume.talkID == talk.id else { return nil }
        return pendingResume.position
    }

    private func playbackDidChange() {
        let position = player.currentTime().seconds
        guard position.isFinite else { return }
        watchActivity.playbackDidChange(position: position, rate: isPlaying ? Double(player.rate) : 0)
    }

    func pause() {
        logger.notice("Pause requested by the app")
        diagnostics.playbackRequestEnded()
        player.pause()
    }

    // MARK: Picture in Picture

    func pictureInPictureWillStart(in playerViewController: AVPlayerViewController) {
        pictureInPictureViewController = playerViewController
        isPictureInPictureActive = true
    }

    func pictureInPictureDidStop(in playerViewController: AVPlayerViewController) {
        if pictureInPictureViewController === playerViewController {
            pictureInPictureViewController = nil
        }
        isPictureInPictureActive = pictureInPictureViewController != nil
    }

    /// Closes the Picture in Picture window, if there is one.
    ///
    /// `AVPlayerViewController` has no API to stop Picture in Picture, so this detaches the shared player from the
    /// view controller that is in Picture in Picture, which makes the system close its window.
    func stopPictureInPicture() {
        guard let playerViewController = pictureInPictureViewController else { return }
        logger.info("Stopping picture in picture to play a different talk")
        playerViewController.player = nil
        pictureInPictureViewController = nil
        isPictureInPictureActive = false
    }

    func restoreUserInterface() async {
        guard let currentTalk, let currentRecording else { return }
        await onRestoreUserInterface?(currentTalk, currentRecording)
    }
}
