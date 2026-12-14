//
//  WatchActivity.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents
import CoreSpotlight
import Foundation
import MediaCCCApi
import Synchronization
import UniformTypeIdentifiers

/// What a watch activity carries between devices: which talk, and how far into it.
nonisolated struct WatchActivityPayload: Equatable, Sendable {
    /// Also listed under `NSUserActivityTypes` in Info.plist, which Handoff requires on both devices.
    static let activityType = "nl.bernson.CCCTube.watch"

    enum Key {
        static let talkID = "id"
        static let position = "position"
    }

    let talkID: String
    /// Seconds from the start of the talk.
    let position: TimeInterval

    init(talkID: String, position: TimeInterval) {
        self.talkID = talkID
        self.position = max(0, position)
    }

    init?(activity: NSUserActivity) {
        guard activity.activityType == Self.activityType else { return nil }
        let talkID = activity.userInfo?[Key.talkID] as? String ?? activity.targetContentIdentifier
        guard let talkID, !talkID.isEmpty else { return nil }
        let position = (activity.userInfo?[Key.position] as? NSNumber)?.doubleValue ?? 0
        self.init(talkID: talkID, position: position)
    }

    var userInfo: [String: Any] {
        [Key.talkID: talkID, Key.position: position]
    }

    /// The talk's page on media.ccc.de, which a device without HackerTube opens in the browser instead.
    static func webpageURL(for talkURL: URL, at position: TimeInterval) -> URL {
        // media.ccc.de starts its player at the `t` fragment, like the timestamped links its share menu makes.
        guard position >= 1, var components = URLComponents(url: talkURL, resolvingAgainstBaseURL: false) else {
            return talkURL
        }
        components.fragment = "t=\(Int(position))"
        return components.url ?? talkURL
    }
}

/// The playback position at a moment in time, from which the position at any later moment follows.
///
/// This lets the activity report an up-to-date position without observing every tick of the player.
nonisolated struct PlaybackClock: Equatable, Sendable {
    var position: TimeInterval
    /// Zero while paused or buffering.
    var rate: Double
    var anchor: ContinuousClock.Instant

    func position(at instant: ContinuousClock.Instant) -> TimeInterval {
        let elapsed = anchor.duration(to: instant)
        let elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return position + rate * max(0, elapsedSeconds)
    }
}

/// Advertises the talk in the shared player as the user's current activity, for Handoff, Spotlight, Siri
/// suggestions, and as the talk Siri means by "this video".
///
/// Playback events only set `needsSave`. The position is filled in when the system saves the activity.
@MainActor
final class WatchActivity {
    private var activity: NSUserActivity?
    private let delegate = WatchActivityDelegate()

    func begin(talk: Talk) {
        activity?.invalidate()

        let activity = NSUserActivity(activityType: WatchActivityPayload.activityType)
        activity.title = talk.title
        activity.targetContentIdentifier = talk.id
        activity.requiredUserInfoKeys = [WatchActivityPayload.Key.talkID]
        activity.appEntityIdentifier = EntityIdentifier(for: TalkEntity.self, identifier: talk.id)
        activity.isEligibleForSearch = true
        #if os(tvOS)
            // There is no Handoff to or from Apple TV.
            activity.isEligibleForHandoff = false
        #else
            activity.isEligibleForHandoff = true
            activity.isEligibleForPrediction = true
            activity.persistentIdentifier = talk.id
            activity.contentAttributeSet = Self.searchableAttributes(for: talk)
        #endif

        delegate.track(talk: talk)
        delegate.userActivityWillSave(activity)
        activity.delegate = delegate
        activity.becomeCurrent()
        self.activity = activity
    }

    /// Call when playback starts, stops, seeks, or every now and then while it plays.
    func playbackDidChange(position: TimeInterval, rate: Double) {
        guard let activity else { return }
        delegate.update(PlaybackClock(position: position, rate: rate, anchor: .now))
        activity.needsSave = true
    }

    #if !os(tvOS)
    private static func searchableAttributes(for talk: Talk) -> CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: .movie)
        attributes.displayName = talk.title
        attributes.contentDescription = talk.subtitle ?? talk.description
        attributes.keywords = [talk.conferenceTitle] + talk.persons + talk.tags
        if talk.duration > 0 {
            attributes.duration = NSNumber(value: talk.duration)
        }
        return attributes
    }
    #endif
}

/// Fills in the activity when the system saves it, which is not guaranteed to happen on the main thread.
nonisolated final class WatchActivityDelegate: NSObject, NSUserActivityDelegate {
    private struct Snapshot: Sendable {
        let talkID: String
        let talkURL: URL
        let duration: TimeInterval
        var clock: PlaybackClock
    }

    private let snapshot = Mutex<Snapshot?>(nil)

    func track(talk: Talk) {
        let snapshot = Snapshot(
            talkID: talk.id,
            talkURL: talk.frontendLink,
            duration: talk.duration,
            clock: PlaybackClock(position: 0, rate: 0, anchor: .now)
        )
        self.snapshot.withLock { $0 = snapshot }
    }

    func update(_ clock: PlaybackClock) {
        snapshot.withLock { $0?.clock = clock }
    }

    func userActivityWillSave(_ userActivity: NSUserActivity) {
        guard let snapshot = snapshot.withLock({ $0 }) else { return }
        var position = snapshot.clock.position(at: .now)
        if snapshot.duration > 0 {
            position = min(position, snapshot.duration)
        }
        let payload = WatchActivityPayload(talkID: snapshot.talkID, position: position)
        userActivity.addUserInfoEntries(from: payload.userInfo)
        userActivity.webpageURL = WatchActivityPayload.webpageURL(for: snapshot.talkURL, at: payload.position)
    }
}
