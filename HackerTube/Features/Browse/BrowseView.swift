//
//  BrowseView.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 30/07/2022.
//

import MediaCCCApi
import SwiftUI

struct BrowseView: View {
    enum TalksQuery: Equatable {
        case recent
        case popular

        var localizedTitle: String {
            switch self {
            case .recent:
                return String(localized: "Recent")
            case .popular:
                return String(localized: "Popular")
            }
        }
    }

    let query: TalksQuery

    @Binding var path: [Destination]
    @State var year: Int = Calendar.current.component(.year, from: .now)
    @State var talks: [Talk] = []
    @State var isLoading = true
    @State var error: Error?

    @Environment(ApiService.self) var api

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                #if os(tvOS)
                    if query == .popular {
                        YearPicker(year: $year)
                            .pickerStyle(.menu)
                    }
                #endif

                TalksGrid(talks: talks)
            }
            .toolbar {
                #if !os(tvOS)
                    if query == .popular {
                        #if !os(visionOS) // Sigh...
                        if #available(iOS 26.0, *) {
                            ToolbarSpacer(.flexible, placement: .topBarTrailing)
                        }
                        #endif

                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                YearPicker(year: $year)
                            } label: {
                                Label("Year", systemImage: "calendar")
                            }
                        }
                    }

                    SettingsToolbarItem()
                #endif
            }
            .overlay {
                if isLoading {
                    ProgressView()
                } else if talks.isEmpty {
                    Text("No talks found")
                }
            }
            #if !os(tvOS)
                .navigationTitle(query.localizedTitle)
            #endif
            .task(id: year) {
                isLoading = true
                defer { isLoading = false }
                await refresh()
            }
            .refreshable {
                await refresh()
            }
            .alert("Failed to load data from the media.ccc.de API", error: $error)
            .appDestinations()
        }
    }

    func refresh() async {
        do {
            switch query {
            case .recent:
                talks = try await api.recentTalks()
            case .popular:
                talks = try await api.popularTalks(in: year)
            }
        } catch is CancellationError {
        } catch {
            self.error = error
        }
    }
}

private struct YearPicker: View {
    @Binding var year: Int
    let firstYear: Int = 2000
    let currentYear = Calendar.current.component(.year, from: .now)
    var body: some View {
        Picker("Year", selection: $year) {
            ForEach(Array(firstYear...currentYear).reversed(), id: \.self) { year in
                Text(year, format: .number.grouping(.never))
                    .tag(year)
            }
        }
    }
}

#Preview {
    BrowseView(query: .popular, path: .constant([]), talks: [.example])
        .environment(ApiService())
        .environment(AppCoordinator(playback: PlaybackController()))
}
