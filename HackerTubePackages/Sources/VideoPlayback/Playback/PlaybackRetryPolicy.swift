//
//  PlaybackRetryPolicy.swift
//  HackerTubePackages
//
//  Created by Mathijs Bernson on 21/12/2026.
//

import Foundation

/// Decides whether and when a recording that failed to play is requested again.
///
/// The media.ccc.de CDN redirects every request to one of its mirrors, and some of those are unreachable at times.
/// `AVPlayer` gives up on the first failure, while a new request is likely to be sent to a different mirror.
public struct PlaybackRetryPolicy: Sendable {
    /// How long to wait before each retry. There are as many retries as there are delays.
    var delays: [Duration] = [.milliseconds(250), .seconds(1), .seconds(2), .seconds(4)]

    public init() {
    }

    public init(delays: [Duration]) {
        self.delays = delays
    }

    /// Returns how long to wait before retrying, or `nil` when playback should be given up.
    public func delay(afterFailure error: (any Error)?, previousRetries: Int) -> Duration? {
        guard delays.indices.contains(previousRetries), let error, Self.isMirrorFailure(error) else { return nil }
        return delays[previousRetries]
    }

    /// Whether an error can be specific to the mirror that was used, as opposed to the recording or this device.
    static func isMirrorFailure(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSURLErrorDomain, mirrorFailureCodes.contains(URLError.Code(rawValue: error.code)) {
            return true
        }
        // AVFoundation wraps the network error in its own.
        return error.underlyingErrors.contains(where: isMirrorFailure)
    }

    private static let mirrorFailureCodes: Set<URLError.Code> = [
        .cannotConnectToHost,
        .cannotFindHost,
        .dnsLookupFailed,
        .timedOut,
        .networkConnectionLost,
        .badServerResponse,
        .resourceUnavailable,
        .fileDoesNotExist,
        .secureConnectionFailed,
        .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot,
        .serverCertificateNotYetValid,
        .serverCertificateUntrusted,
    ]
}
