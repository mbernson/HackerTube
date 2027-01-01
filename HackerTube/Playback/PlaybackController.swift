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
import VideoPlayback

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
    /// The language of the audio track that is playing, if known.
    private(set) var currentLanguage: Locale.LanguageCode?

    /// The options of the current talk, to offer in the player.
    private(set) var options: PlaybackOptions?

    /// Whether the user wants the current recording to play. This is also true while it is loading, or when it failed.
    var isPlaybackRequested: Bool {
        wantsToPlay || startsWhenLoaded
    }

    /// The talk that the player's current item belongs to. This lags behind ``currentTalk`` while an item is prepared.
    @ObservationIgnored
    private var playerItemTalkID: Talk.ID?

    private(set) var isPlaying = false {
        didSet {
            // Keep the display awake while playback is in progress, regardless of which view is on screen.
            UIApplication.shared.isIdleTimerDisabled = isPlaying
        }
    }

    private(set) var isPictureInPictureActive = false

    /// Whether the current recording could not be played, even after retrying. Loading it again starts over.
    private(set) var didFail = false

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
    private let client = MediaCCCApiClient(urlSession: .mediaCCCApi)

    /// Keeps the current item working, if subtitles were added to it or it was repaired.
    @ObservationIgnored
    private var patchedAsset: PatchedAsset?

    @ObservationIgnored
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "PlaybackController")

    @ObservationIgnored
    private var timeControlObserver: NSKeyValueObservation?

    @ObservationIgnored
    private var mediaSelectionObserver: (any NSObjectProtocol)?

    @ObservationIgnored
    private let retryPolicy: PlaybackRetryPolicy

    @ObservationIgnored
    private var retryTask: Task<Void, Never>?

    /// The number of times the current recording was retried since it last played.
    @ObservationIgnored
    private(set) var retryCount = 0

    /// Whether playback should start once the current recording can be played.
    @ObservationIgnored
    private var wantsToPlay = false

    /// Whether the recording that is being loaded should start playing when it is ready. Pausing cancels that.
    @ObservationIgnored
    private var startsWhenLoaded = false

    /// Identifies the latest recording that is being prepared. It is `nil` once that recording is in the player.
    @ObservationIgnored
    private var preparationID: UUID?

    /// Where playback should start, for as long as the current recording hasn't played.
    @ObservationIgnored
    private var startPosition: TimeInterval?

    /// Observes the item in the player. It is `nil` while a new recording is being prepared.
    @ObservationIgnored
    private var itemStatusObserver: NSKeyValueObservation?

    @ObservationIgnored
    private var rateObserver: (any NSObjectProtocol)?

    /// The audio track that the item started with, if it was replaced because of a switch to that track.
    @ObservationIgnored
    private var reloadedTrack: AVMediaSelectionOption?

    /// Until when changes of the audio track are a result of replacing the item.
    @ObservationIgnored
    private var ignoresTrackChangesUntil = Date.distantPast

    /// What to put in the player for a recording.
    private struct PlaybackSource {
        let asset: AVURLAsset
        /// Has to be kept during playback, if it provides the asset.
        var patchedAsset: PatchedAsset?
    }

    init(retryPolicy: PlaybackRetryPolicy = PlaybackRetryPolicy()) {
        self.retryPolicy = retryPolicy
        playerViewControllerDelegate.playback = self
        timeControlObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) {
            [weak self] player, change in
            let playing = player.timeControlStatus == .playing
            Task { @MainActor [weak self] in
                self?.isPlaying = playing
                if playing {
                    self?.playbackDidStart()
                }
            }
        }
        let rateChangeReasonKey = AVPlayer.rateDidChangeReasonKey
        rateObserver = NotificationCenter.default.addObserver(
            forName: AVPlayer.rateDidChangeNotification, object: player, queue: .main
        ) { [weak self] notification in
            let reason = notification.userInfo?[rateChangeReasonKey] as? AVPlayer.RateDidChangeReason
            MainActor.assumeIsolated { self?.rateDidChange(reason: reason) }
        }
        mediaSelectionObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let item = notification.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.audioTrackDidChange(in: item) }
        }
    }

    /// Loads the selected recording, and keeps the other options to offer them in the player.
    func load(_ options: PlaybackOptions, autoplay: Bool) async {
        self.options = options
        await load(
            talk: options.talk, recording: options.selectedRecording, language: options.selectedLanguage,
            autoplay: autoplay)
    }

    /// Applies a choice that the user made in the player, and remembers it for the next talks.
    func select(_ choice: PlaybackOptions.Choice) {
        guard var options else { return }
        options.select(choice)
        options.preferences.remember(choice, in: .standard)
        switchOptions(to: options)
    }

    /// Switches to the options that were selected elsewhere, if their talk is loaded. This doesn't start playback.
    func switchOptions(to options: PlaybackOptions) {
        guard currentTalk?.id == options.talk.id else { return }
        let autoplay = isPlaybackRequested
        Task {
            await load(options, autoplay: autoplay)
        }
    }

    /// Loads a recording into the shared player, replacing the current item.
    ///
    /// If the recording is already loaded, this only switches the language and starts playback when requested.
    /// A different recording of the same talk continues at the current position.
    /// - Parameter language: The language to play, or `nil` to leave the choice to the system.
    func load(talk: Talk, recording: Recording, language: Locale.LanguageCode? = nil, autoplay: Bool) async {
        let isReload = recording == currentRecording && didFail
        logger.notice(
            """
            Load talk \(talk.id, privacy: .public), recording: \(recording.filename, privacy: .public), \
            mime type: \(recording.mimeType, privacy: .public), autoplay: \(autoplay), \
            already loaded: \(recording == self.currentRecording), reload after failure: \(isReload)
            """)
        startsWhenLoaded = autoplay
        if recording == currentRecording && !isReload {
            if let language, language != currentLanguage {
                preferLanguage(language)
                await selectAudioTrack(for: language)
            }
            // The load that is still preparing this recording starts playback when it is done.
            guard preparationID == nil else { return }
        } else {
            // A different talk replaces the one in Picture in Picture. Close the PiP window, so the new talk only
            // plays in the view that started it instead of in both places at once.
            if talk.id != currentTalk?.id {
                stopPictureInPicture()
            }
            preferLanguage(language ?? (isReload ? currentLanguage : nil))
            // Another recording may have been loaded in the meantime.
            guard await prepareForPlayback(recording: recording, talk: talk) else { return }
            if let startPosition {
                await seek(to: startPosition)
            }
            guard currentRecording == recording else { return }
            if !startsWhenLoaded, player.rate == 0 {
                await preroll()
            }
        }
        if autoplay {
            // The user may have left the player while the recording was being prepared.
            guard startsWhenLoaded else {
                logger.notice("Not starting \(recording.filename, privacy: .public), it was paused while loading")
                return
            }
            play()
        }
    }

    /// Puts a recording in the player. A recording of the talk that is already in the player continues at the same position.
    /// - Returns: `false` if another recording was loaded in the meantime.
    private func prepareForPlayback(recording: Recording, talk: Talk) async -> Bool {
        // Claim the slot before suspending, so a concurrent load for the same recording is skipped.
        let preparationID = UUID()
        self.preparationID = preparationID
        if talk.id != currentTalk?.id {
            startPosition = nil
        }
        if talk.id != options?.talk.id {
            options = nil
        }
        currentTalk = talk
        currentRecording = recording
        retryTask?.cancel()
        retryTask = nil
        retryCount = 0
        didFail = false
        wantsToPlay = false
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil

        player.defaultRate = UserDefaults.standard.float(forKey: UserDefaultsKey.playbackRate.rawValue)

        async let loadingSource = loadSource(recording: recording, talk: talk)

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

        let source = await loadingSource

        // Another recording may have been loaded while the artwork and subtitles were being fetched.
        guard self.preparationID == preparationID else { return false }
        self.preparationID = nil

        // Continue where the previous recording of the same talk was. It kept playing until now, unless it failed or
        // hadn't started, in which case the position is known already.
        if startPosition == nil, playerItemTalkID == talk.id {
            let position = player.currentTime().seconds
            if position.isFinite, position > 0 {
                startPosition = position
            }
        }

        reloadedTrack = nil
        replaceCurrentItem(with: source, metadata: metadata)
        playerItemTalkID = talk.id
        logger.info(
            """
            Preparing playback of recording: \(recording.recordingURL.absoluteString, privacy: .public), \
            position: \(self.startPosition ?? 0)
            """)
        return true
    }

    private func replaceCurrentItem(with source: PlaybackSource, metadata: [AVMetadataItem]) {
        let playerItem = AVPlayerItem(asset: source.asset, automaticallyLoadedAssetKeys: [.commonMetadata])
        playerItem.externalMetadata = metadata
        itemStatusObserver = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in
                self?.itemDidFail(item)
            }
        }
        player.replaceCurrentItem(with: playerItem)
        patchedAsset = source.patchedAsset
    }

    // MARK: Switching audio tracks

    private func audioTrackDidChange(in item: AVPlayerItem?) {
        guard ignoresTrackChangesUntil < .now else { return }
        // The player may go back to the start right after this.
        let position = player.currentTime()
        Task {
            await updateCurrentLanguage()
            if let item, item === player.currentItem, playsOverAirPlay, position.seconds > 1 {
                await reload(item, at: position)
            }
        }
    }

    /// Whether the sound is sent to other devices, like HomePods.
    private var playsOverAirPlay: Bool {
        #if os(tvOS)
            AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        #else
            false
        #endif
    }

    /// Replaces the item with one that plays the selected audio track from the start.
    ///
    /// When an item switches tracks while an Apple TV plays on HomePods, it goes back to an earlier position, and its
    /// sound continues after pausing. See `docs/playback-reliability.md`.
    private func reload(_ item: AVPlayerItem, at position: CMTime) async {
        guard let asset = item.asset as? AVURLAsset,
            let group = try? await asset.loadMediaSelectionGroup(for: .audible),
            let track = item.currentMediaSelection.selectedMediaOption(in: group), track != reloadedTrack,
            item === player.currentItem, preparationID == nil, ignoresTrackChangesUntil < .now
        else { return }
        logger.notice("Loading the item again, because its audio track changed")
        reloadedTrack = track
        ignoresTrackChangesUntil = .distantFuture
        defer { ignoresTrackChangesUntil = .now + 2 }

        let wasPlaying = player.timeControlStatus != .paused
        player.pause()
        // Without this, the new item can start with a different track.
        preferLanguage(track.locale?.language.languageCode)
        startPosition = position.seconds
        replaceCurrentItem(
            with: PlaybackSource(asset: asset, patchedAsset: patchedAsset), metadata: item.externalMetadata)
        guard let newItem = player.currentItem else { return }
        newItem.select(track, in: group)
        await seek(to: position.seconds)
        if wasPlaying, newItem === player.currentItem, preparationID == nil {
            play()
        }
    }

    // MARK: Retrying

    private func itemDidFail(_ item: AVPlayerItem) {
        // Ignore an item that has been replaced, or is about to be.
        guard item === player.currentItem, itemStatusObserver != nil, let currentTalk, let currentRecording
        else { return }

        let position = item.currentTime().seconds
        if position.isFinite, position > 0 {
            startPosition = position
        }

        guard let delay = retryPolicy.delay(afterFailure: item.error, previousRetries: retryCount) else {
            logger.error(
                "Giving up on \(currentRecording.filename, privacy: .public) after \(self.retryCount) retries")
            didFail = true
            return
        }

        retryCount += 1
        logger.notice(
            """
            Retry \(self.retryCount) of \(currentRecording.filename, privacy: .public) \
            in \(delay, privacy: .public), position: \(self.startPosition ?? 0)
            """)
        let metadata = item.externalMetadata
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // The previous asset keeps using the mirror that failed, so it can't be used again.
            guard let source = await self?.loadSource(recording: currentRecording, talk: currentTalk) else { return }
            guard !Task.isCancelled else { return }
            self?.retry(metadata: metadata, source: source)
        }
    }

    private func retry(metadata: [AVMetadataItem], source: PlaybackSource) {
        // Replacing the item resets the player, so remember whether it has to play.
        let wantsToPlay = wantsToPlay
        replaceCurrentItem(with: source, metadata: metadata)
        if let startPosition {
            player.seek(to: CMTime(seconds: startPosition, preferredTimescale: 600))
        }
        if wantsToPlay {
            play()
        }
    }

    private func playbackDidStart() {
        wantsToPlay = true
        retryCount = 0
        startPosition = nil
    }

    private func rateDidChange(reason: AVPlayer.RateDidChangeReason?) {
        // The user can pause in the player's own controls. A failure also stops the player, but must not count as
        // a pause, or playback would not continue after a retry.
        let isPause = reason == .setRateCalled || reason == .audioSessionInterrupted || reason == .appBackgrounded
        if isPause, player.timeControlStatus == .paused, player.currentItem?.status != .failed {
            wantsToPlay = false
            // While the next recording is being prepared, the previous one can still be paused.
            if preparationID != nil {
                startsWhenLoaded = false
            }
        }
    }

    /// Whether to change the order of the video and audio data.
    ///
    /// Without this, the sound stops after a while when an Apple TV plays it on HomePods.
    private var groupsChunks: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    /// Adds subtitles to the recording or changes its header if needed, and otherwise plays it as it is.
    private func loadSource(recording: Recording, talk: Talk) async -> PlaybackSource {
        // This repairs the recording as well.
        if let patchedAsset = await loadSubtitledAsset(recording: recording, talk: talk) {
            return PlaybackSource(asset: patchedAsset.asset, patchedAsset: patchedAsset)
        }
        let asset = AVURLAsset(
            url: recording.recordingURL,
            options: [AVURLAssetOverrideMIMETypeKey: recording.mimeType]
        )
        guard recording.mimeType == "video/mp4", groupsChunks || recording.languages.count > 1 else {
            return PlaybackSource(asset: asset)
        }
        do {
            var needsPatch = groupsChunks
            if !needsPatch {
                needsPatch = try await needsRepair(asset)
            }
            if needsPatch {
                logger.notice("Changing the header of \(recording.filename, privacy: .public)")
                let patchedAsset = try await PatchedAsset(
                    videoURL: recording.recordingURL, subtitles: [], groupsChunks: groupsChunks)
                return PlaybackSource(asset: patchedAsset.asset, patchedAsset: patchedAsset)
            }
        } catch {
            // If the mirror failed, the player item fails as well, and is retried.
            logger.warning("Playing without checking or repairing the audio tracks: \(error)")
        }
        return PlaybackSource(asset: asset)
    }

    /// Whether the video would play multiple audio tracks at once, instead of offering them as a choice.
    ///
    /// This only needs the header. Play the same asset afterwards, so that the header isn't loaded twice.
    private func needsRepair(_ asset: AVURLAsset) async throws -> Bool {
        var enabledCount = 0
        for track in try await asset.loadTracks(withMediaType: .audio) where try await track.load(.isEnabled) {
            enabledCount += 1
        }
        return enabledCount > 1
    }

    /// Adds the talk's subtitles to the recording. Returns `nil` when there are none, or when that isn't possible, in
    /// which case the recording should be played as it is.
    private func loadSubtitledAsset(recording: Recording, talk: Talk) async -> PatchedAsset? {
        // Only for mp4 files, we support adding in the subtitles dynamically.
        guard recording.mimeType == "video/mp4" else { return nil }
        do {
            // Like the website, hide WebVTT files in the "todo" state, which are placeholders or unfinished.
            // SubRip files in that state are usable, machine-generated transcripts.
            let subtitles = try await client.recordings(for: talk)
                .filter { $0.isSubtitle && !($0.mimeType == "text/vtt" && $0.state == "todo") }
                .map { PatchedAsset.SubtitleFile(url: $0.recordingURL, language: $0.language) }
            guard !subtitles.isEmpty else { return nil }
            return try await PatchedAsset(
                videoURL: recording.recordingURL, subtitles: subtitles, groupsChunks: groupsChunks)
        } catch {
            logger.warning("Playing without subtitles: \(error)")
            return nil
        }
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
            observation = player.observe(\.status, options: [.initial, .new]) { player, change in
                if player.status == .readyToPlay {
                    continuation.resume(returning: true)
                } else if player.status == .failed {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    func play() {
        wantsToPlay = true
        startsWhenLoaded = false
        player.play()
    }

    private func seek(to position: TimeInterval) async {
        guard await waitUntilReadyToPlay() else { return }
        let didSeek = await player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        // From now on, the player knows the position, and the user may change it before playback starts.
        if didSeek, player.currentItem?.status == .readyToPlay {
            startPosition = nil
        }
    }

    func pause() {
        wantsToPlay = false
        startsWhenLoaded = false
        player.pause()
    }

    // MARK: Language

    /// Makes the player pick the audio track in this language for new items.
    private func preferLanguage(_ language: Locale.LanguageCode?) {
        let criteria = language.map {
            AVPlayerMediaSelectionCriteria(
                preferredLanguages: [$0.identifier], preferredMediaCharacteristics: nil)
        }
        player.setMediaSelectionCriteria(criteria, forMediaCharacteristic: .audible)
        currentLanguage = language
    }

    /// Switches the item that is playing to the audio track in this language, if it has one.
    private func selectAudioTrack(for language: Locale.LanguageCode) async {
        guard let item = player.currentItem,
            let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
            let option = group.options.first(where: { $0.locale?.language.languageCode == language })
        else { return }
        item.select(option, in: group)
    }

    /// Updates the current language after the audio track was changed, for example in the player's own menu.
    private func updateCurrentLanguage() async {
        guard preparationID == nil, let item = player.currentItem, let recording = currentRecording,
            let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
            item === player.currentItem, recording == currentRecording,
            let language = item.currentMediaSelection.selectedMediaOption(in: group)?.locale?.language.languageCode,
            recording.languages.contains(language)
        else { return }
        // The system stops selecting tracks by itself once one was selected explicitly. When this class does that, the
        // current language is updated beforehand, so a different language was chosen in the player's own menu.
        let isChosen = !item.currentMediaSelection.mediaSelectionCriteriaCanBeAppliedAutomatically(to: group)
        logger.info("Audio track language: \(language.identifier, privacy: .public), chosen: \(isChosen)")
        if isChosen, language != currentLanguage {
            PlaybackPreferences.saveChosenLanguage(language, in: .standard)
            // Keep this language when the recording has to be loaded again.
            preferLanguage(language)
        } else {
            currentLanguage = language
        }
        options?.selectedLanguage = language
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
