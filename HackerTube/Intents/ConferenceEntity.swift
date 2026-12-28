//
//  ConferenceEntity.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents
import MediaCCCApi

/// A conference or lecture series as the system sees it, such as a Chaos Communication Congress.
struct ConferenceEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Conference", numericFormat: "\(placeholder: .int) conferences")
    static let defaultQuery = ConferenceEntityQuery()

    /// The conference's acronym, such as `38c3`. Unlike the slug that `Conference` uses as its `id`, the API can
    /// look a conference up by its acronym. Saved shortcuts store it, so it must never change.
    let id: String

    @Property(title: "Title")
    var title: String

    @Property(title: "Description")
    var details: String?

    @Property(title: "Website")
    var website: URL?

    @Property(title: "Latest Release")
    var latestRelease: Date?

    init(conference: Conference) {
        id = conference.acronym
        title = conference.title
        details = conference.description
        website = conference.link
        latestRelease = conference.eventLastReleasedAt
    }

    var displayRepresentation: DisplayRepresentation {
        // People say "38C3" more often than the full title, so let Siri match the acronym too.
        DisplayRepresentation(
            title: "\(title)",
            subtitle: "\(id)",
            synonyms: ["\(id)"]
        )
    }
}

struct ConferenceEntityQuery: EntityStringQuery {
    @Dependency private var client: MediaCCCApiClient

    func entities(for identifiers: [ConferenceEntity.ID]) async throws -> [ConferenceEntity] {
        try await withThrowingTaskGroup(of: ConferenceEntity?.self) { group in
            for acronym in identifiers {
                group.addTask { [client] in
                    do {
                        return ConferenceEntity(conference: try await client.conference(acronym: acronym))
                    } catch let MediaCCCError.httpError(statusCode) where statusCode == 404 {
                        return nil
                    }
                }
            }
            return try await group.reduce(into: []) { entities, entity in
                if let entity { entities.append(entity) }
            }
        }
    }

    func entities(matching string: String) async throws -> [ConferenceEntity] {
        // The API can't search conferences, so filter the full list here.
        try await client.conferences()
            .filter { $0.title.localizedStandardContains(string) || $0.acronym.localizedStandardContains(string) }
            .sorted { ($0.eventLastReleasedAt ?? .distantPast) > ($1.eventLastReleasedAt ?? .distantPast) }
            .map(ConferenceEntity.init)
    }

    /// Also the conferences that App Shortcut phrases can name. All of them would exceed Siri's phrase budget.
    func suggestedEntities() async throws -> [ConferenceEntity] {
        try await client.recentConferences(limit: 30).map(ConferenceEntity.init)
    }
}
