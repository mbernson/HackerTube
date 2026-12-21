//
//  PlaybackDiagnostics.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import AVFoundation
import MediaCCCApi
import os.log

/// Logs what the shared player is doing, to find out why playback doesn't start or fails.
///
/// This only observes the player and never changes its state. Filter the console on the category `Playback`.
@MainActor
final class PlaybackDiagnostics {
    /// How long playback may take to start before the state of the player is logged as a problem.
    private static let startTimeout: Duration = .seconds(10)

    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "Playback")
    private let player: AVPlayer
    private var playerObservations: [NSKeyValueObservation] = []
    private var itemObservations: [NSKeyValueObservation] = []
    private var itemNotifications: [any NSObjectProtocol] = []
    private var startTimeoutTask: Task<Void, Never>?

    init(player: AVPlayer) {
        self.player = player
        let logger = logger
        playerObservations = [
            player.observe(\.status, options: [.initial, .new]) { player, _ in
                logger.notice("Player status: \(player.status.logDescription, privacy: .public)")
                if let error = player.error {
                    logger.error("Player error: \(describe(error), privacy: .public)")
                }
            },
            player.observe(\.timeControlStatus, options: [.initial, .new]) { player, _ in
                let status = player.timeControlStatus.logDescription
                let reason = player.reasonForWaitingToPlay?.rawValue ?? "none"
                logger.notice(
                    "Time control status: \(status, privacy: .public), waiting reason: \(reason, privacy: .public)")
            },
            player.observe(\.reasonForWaitingToPlay, options: [.new]) { player, _ in
                let reason = player.reasonForWaitingToPlay?.rawValue ?? "none"
                logger.notice("Waiting reason changed: \(reason, privacy: .public)")
            },
        ]
    }

    /// Starts logging the events of an item. Call this before handing the item to the player.
    func observe(_ item: AVPlayerItem, recording: Recording) {
        stopObservingItem()

        let logger = logger
        let filename = recording.filename
        itemObservations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let status = item.status
                logger.notice(
                    "Item status: \(status.logDescription, privacy: .public) [\(filename, privacy: .public)]")
                guard status == .failed else { return }
                Task { @MainActor [weak self] in
                    await self?.logFailure(of: item, recording: recording)
                }
            },
            item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { item, _ in
                logger.debug("Item likely to keep up: \(item.isPlaybackLikelyToKeepUp)")
            },
            item.observe(\.isPlaybackBufferEmpty, options: [.new]) { item, _ in
                logger.debug("Item buffer empty: \(item.isPlaybackBufferEmpty)")
            },
        ]

        observe(AVPlayerItem.failedToPlayToEndTimeNotification, of: item) { notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error
            let description = error.map { describe($0) } ?? "unknown error"
            logger.error(
                "Item failed to play to end: \(description, privacy: .public) [\(filename, privacy: .public)]")
        }
        observe(AVPlayerItem.playbackStalledNotification, of: item) { _ in
            logger.warning("Item stalled [\(filename, privacy: .public)]")
        }
        observe(AVPlayerItem.didPlayToEndTimeNotification, of: item) { _ in
            logger.notice("Item played to end [\(filename, privacy: .public)]")
        }
        observe(AVPlayerItem.newErrorLogEntryNotification, of: item) { notification in
            guard let event = (notification.object as? AVPlayerItem)?.errorLog()?.events.last else { return }
            logger.error(
                """
                Item error log: \(event.errorDomain, privacy: .public) \(event.errorStatusCode), \
                \(event.errorComment ?? "no comment", privacy: .public), \
                uri: \(event.uri ?? "none", privacy: .public)
                """)
        }
    }

    /// Call when playback is requested. Logs the state of the player if it hasn't started after a while.
    func playbackRequested() {
        logger.notice("Play requested, \(self.playerState, privacy: .public)")
        startTimeoutTask?.cancel()
        startTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.startTimeout)
            guard !Task.isCancelled, let self, player.timeControlStatus != .playing else { return }
            logger.error(
                "Not playing \(Self.startTimeout, privacy: .public) after play request, \(self.playerState, privacy: .public)"
            )
        }
    }

    /// Call when playback is paused by the app or replaced, so that not playing is no longer reported as a problem.
    func playbackRequestEnded() {
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
    }

    // MARK: Private

    private func observe(
        _ name: Notification.Name, of item: AVPlayerItem, using block: @escaping @Sendable (Notification) -> Void
    ) {
        itemNotifications.append(
            NotificationCenter.default.addObserver(forName: name, object: item, queue: nil, using: block))
    }

    private func stopObservingItem() {
        itemObservations.forEach { $0.invalidate() }
        itemObservations = []
        itemNotifications.forEach { NotificationCenter.default.removeObserver($0) }
        itemNotifications = []
    }

    private func logFailure(of item: AVPlayerItem, recording: Recording) async {
        let error = item.error.map { describe($0) } ?? "unknown error"
        logger.error(
            """
            Item failed: \(error, privacy: .public), mime type: \(recording.mimeType, privacy: .public), \
            url: \(recording.recordingURL.absoluteString, privacy: .public)
            """)

        // Tells an unsupported format apart from a network problem.
        do {
            let isPlayable = try await item.asset.load(.isPlayable)
            logger.error("Failed item's asset is playable: \(isPlayable)")
        } catch {
            logger.error("Failed item's asset could not be loaded: \(describe(error), privacy: .public)")
        }
    }

    private var playerState: String {
        var parts = [
            "player: \(player.status.logDescription)",
            "time control: \(player.timeControlStatus.logDescription)",
            "waiting reason: \(player.reasonForWaitingToPlay?.rawValue ?? "none")",
            "rate: \(player.rate)",
            "default rate: \(player.defaultRate)",
        ]
        if let item = player.currentItem {
            let buffered = item.loadedTimeRanges.map(\.timeRangeValue)
                .map { "\($0.start.seconds)-\($0.end.seconds)" }
                .joined(separator: ", ")
            parts += [
                "item: \(item.status.logDescription)",
                "position: \(item.currentTime().seconds)",
                "likely to keep up: \(item.isPlaybackLikelyToKeepUp)",
                "buffer empty: \(item.isPlaybackBufferEmpty)",
                "buffered: [\(buffered)]",
            ]
            if let error = item.error {
                parts.append("item error: \(describe(error))")
            }
        } else {
            parts.append("item: none")
        }
        return parts.joined(separator: ", ")
    }
}

/// Describes an error including its underlying errors, which is where AVFoundation puts the actual cause.
nonisolated private func describe(_ error: any Error) -> String {
    let error = error as NSError
    var description = "\(error.domain) \(error.code) \"\(error.localizedDescription)\""
    if let reason = error.localizedFailureReason {
        description += " (\(reason))"
    }
    // The CDN redirects to mirrors, so this can be a different host than the recording's URL.
    if let failingURL = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL {
        description += " [failing url: \(failingURL.absoluteString)]"
    }
    for underlyingError in error.underlyingErrors {
        description += " <- \(describe(underlyingError))"
    }
    return description
}

nonisolated extension AVPlayer.Status {
    fileprivate var logDescription: String {
        switch self {
        case .unknown: "unknown"
        case .readyToPlay: "readyToPlay"
        case .failed: "failed"
        @unknown default: "unrecognized (\(rawValue))"
        }
    }
}

nonisolated extension AVPlayerItem.Status {
    fileprivate var logDescription: String {
        switch self {
        case .unknown: "unknown"
        case .readyToPlay: "readyToPlay"
        case .failed: "failed"
        @unknown default: "unrecognized (\(rawValue))"
        }
    }
}

nonisolated extension AVPlayer.TimeControlStatus {
    fileprivate var logDescription: String {
        switch self {
        case .paused: "paused"
        case .waitingToPlayAtSpecifiedRate: "waiting"
        case .playing: "playing"
        @unknown default: "unrecognized (\(rawValue))"
        }
    }
}
