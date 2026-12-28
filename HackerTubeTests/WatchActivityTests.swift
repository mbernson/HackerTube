//
//  WatchActivityTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import Foundation
import Testing

@testable import HackerTube

@Suite struct WatchActivityTests {
    let id = "44ab627f-ed5d-522b-b84b-15a3ed761895"
    let talkURL = URL(string: "https://media.ccc.de/v/38c3-example")!

    @Test func `Payload survives a round trip through an activity`() throws {
        let activity = NSUserActivity(activityType: WatchActivityPayload.activityType)
        activity.userInfo = WatchActivityPayload(talkID: id, position: 754.5).userInfo
        #expect(WatchActivityPayload(activity: activity) == WatchActivityPayload(talkID: id, position: 754.5))
    }

    @Test func `Payload without a position starts at the beginning`() {
        let activity = NSUserActivity(activityType: WatchActivityPayload.activityType)
        activity.targetContentIdentifier = id
        #expect(WatchActivityPayload(activity: activity) == WatchActivityPayload(talkID: id, position: 0))
    }

    @Test func `Activities of another type are ignored`() {
        let activity = NSUserActivity(activityType: "com.example.other")
        activity.userInfo = WatchActivityPayload(talkID: id, position: 10).userInfo
        #expect(WatchActivityPayload(activity: activity) == nil)
    }

    @Test func `Web URL starts at the position`() {
        let url = WatchActivityPayload.webpageURL(for: talkURL, at: 754.9)
        #expect(url.absoluteString == "https://media.ccc.de/v/38c3-example#t=754")
    }

    @Test func `Web URL at the start has no fragment`() {
        #expect(WatchActivityPayload.webpageURL(for: talkURL, at: 0.4) == talkURL)
    }

    @Test func `Clock advances at the playback rate`() {
        let anchor = ContinuousClock.now
        let clock = PlaybackClock(position: 100, rate: 1.5, anchor: anchor)
        #expect(clock.position(at: anchor.advanced(by: .seconds(10))) == 115)
    }

    @Test func `Paused clock stands still`() {
        let anchor = ContinuousClock.now
        let clock = PlaybackClock(position: 100, rate: 0, anchor: anchor)
        #expect(clock.position(at: anchor.advanced(by: .seconds(60))) == 100)
    }
}
