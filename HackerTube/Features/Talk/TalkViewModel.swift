//
//  TalkViewModel.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 29/12/2023.
//

import AVKit
import MediaCCCApi
import Foundation
import Network

enum CopyrightState: Equatable {
    case loading
    case copyright(String)
    case unknown
}

@Observable
class TalkViewModel {
    var currentTalk: Talk?

    /// What can be played, and what is selected. It is `nil` until the recordings are loaded, or if none can be played.
    var options: PlaybackOptions?

    /// The PDF files that come with the talk, such as the slides.
    private(set) var documents: [Recording] = []

    var copyright: CopyrightState = .loading

    /// The aspect ratio of the talk's video, which is the same for every quality.
    ///
    /// This comes from the best recording, because SD recordings are often stored with non-square pixels
    /// (e.g. 720x576 for a 16:9 video) and audio recordings have no size.
    var videoAspectRatio: CGFloat {
        for recording in options?.recordings ?? [] {
            if let width = recording.width, let height = recording.height, width > 0, height > 0 {
                return CGFloat(width) / CGFloat(height)
            }
        }
        return 16 / 9
    }

    /// Whether the user has turned on Low Data Mode for the current network. This is known once the recordings are loaded.
    var isDataConstrained = false

    private var preferences: PlaybackPreferences {
        PlaybackPreferences(
            userDefaults: userDefaults,
            deviceLanguages: deviceLanguages,
            isDataConstrained: isDataConstrained
        )
    }

    @ObservationIgnored private let client: MediaCCCApiClient
    @ObservationIgnored private let mediaAnalyzer: MediaAnalyzer
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let deviceLanguages: [Locale.LanguageCode]
    @ObservationIgnored private let networkMonitor = NWPathMonitor()

    init(
        userDefaults: UserDefaults = .standard,
        deviceLanguages: [Locale.LanguageCode] = PlaybackPreferences.systemLanguages
    ) {
        client = .init(urlSession: .mediaCCCApi)
        mediaAnalyzer = .init()
        self.userDefaults = userDefaults
        self.deviceLanguages = deviceLanguages
    }

    deinit {
        networkMonitor.cancel()
    }

    func loadRecordings(for talk: Talk) async throws {
        async let networkMonitoring: Void = startNetworkMonitor()
        let recordings = try await client.recordings(for: talk)
        await networkMonitoring
        setRecordings(recordings, for: talk)
    }

    /// Starts monitoring the network if needed, and waits until the first path is known. This takes milliseconds.
    ///
    /// SwiftUI can create view models that are never used, so this isn't done in the initializer.
    private func startNetworkMonitor() async {
        guard networkMonitor.pathUpdateHandler == nil else { return }
        let (firstPath, continuation) = AsyncStream<Void>.makeStream()
        networkMonitor.pathUpdateHandler = { [weak self] path in
            // The monitor uses the main queue.
            MainActor.assumeIsolated { self?.isDataConstrained = path.isConstrained }
            continuation.finish()
        }
        networkMonitor.start(queue: .main)
        for await _ in firstPath {}
    }

    func setRecordings(_ allRecordings: [Recording], for talk: Talk) {
        currentTalk = talk
        options = PlaybackOptions(talk: talk, recordings: allRecordings, preferences: preferences)
        documents = allRecordings.filter(\.isPDF)
    }

    /// Applies a choice that the user made, and remembers it for the next talks.
    func select(_ choice: PlaybackOptions.Choice) {
        let preferences = preferences
        options?.preferences = preferences
        options?.select(choice)
        preferences.remember(choice, in: userDefaults)
    }

    // MARK: Copyright

    /// Looks for copyright information in the recordings, once those are loaded.
    ///
    /// This opens the recordings one by one, which can take many seconds, so only call it when the information is shown.
    func loadCopyright() async {
        guard currentTalk != nil, copyright == .loading else { return }
        for recording in options?.recordings ?? [] where copyright == .loading {
            if let copyrightString = try? await mediaAnalyzer.copyrightMetadata(for: recording) {
                copyright = .copyright(copyrightString)
            }
            // Keep the loading state, so that it starts over when the information is shown again.
            guard !Task.isCancelled else { return }
        }
        if copyright == .loading {
            copyright = .unknown
        }
    }
}
