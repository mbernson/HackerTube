//
//  PlaybackRetryPolicyTests.swift
//  HackerTubeTests
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import AVFoundation
import Foundation
import Testing

@testable import VideoPlayback

@Suite struct PlaybackRetryPolicyTests {
    let policy = PlaybackRetryPolicy(delays: [.seconds(1), .seconds(2)])

    @Test func `Retries an unreachable mirror until the delays run out`() {
        let error = URLError(.cannotConnectToHost)
        #expect(policy.delay(afterFailure: error, previousRetries: 0) == .seconds(1))
        #expect(policy.delay(afterFailure: error, previousRetries: 1) == .seconds(2))
        #expect(policy.delay(afterFailure: error, previousRetries: 2) == nil)
    }

    @Test func `Finds a mirror failure inside an AVFoundation error`() {
        let error = NSError(
            domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue,
            userInfo: [NSUnderlyingErrorKey: URLError(.timedOut)])
        #expect(policy.delay(afterFailure: error, previousRetries: 0) == .seconds(1))
    }

    @Test func `Does not retry other failures`() {
        #expect(policy.delay(afterFailure: AVError(.fileFormatNotRecognized), previousRetries: 0) == nil)
        #expect(policy.delay(afterFailure: URLError(.notConnectedToInternet), previousRetries: 0) == nil)
        #expect(policy.delay(afterFailure: nil, previousRetries: 0) == nil)
    }
}
