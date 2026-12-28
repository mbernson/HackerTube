//
//  TalkEntity.swift
//  HackerTube
//
//  Created by Mathijs Bernson on 14/12/2026.
//

import AppIntents
import MediaCCCApi

/// A talk as the system sees it: in Siri, Shortcuts, and as the subject of the watch activity.
struct TalkEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Talk", numericFormat: "\(placeholder: .int) talks")
    static let defaultQuery = TalkEntityQuery()

    /// The talk's GUID, which is stable across launches and devices. Saved shortcuts store it, so it must never
    /// change.
    let id: String

    @Property(title: "Title")
    var title: String

    @Property(title: "Subtitle")
    var subtitle: String?

    @Property(title: "Speakers")
    var speakers: [String]

    @Property(title: "Conference")
    var conferenceTitle: String

    @Property(title: "Duration")
    var duration: Measurement<UnitDuration>

    @Property(title: "Language")
    var language: String?

    @Property(title: "Tags")
    var tags: [String]

    @Property(title: "Release Date")
    var releaseDate: Date?

    @Property(title: "Description")
    var details: String?

    @Property(title: "Web Page")
    var webPageURL: URL

    let thumbnailURL: URL?

    init(talk: Talk) {
        id = talk.id
        thumbnailURL = talk.thumbURL
        title = talk.title
        subtitle = talk.subtitle
        speakers = talk.persons
        conferenceTitle = talk.conferenceTitle
        duration = Measurement(value: talk.duration, unit: .seconds)
        language = talk.originalLanguage
        tags = talk.tags
        releaseDate = talk.releaseDate
        details = talk.description
        webPageURL = talk.frontendLink
    }

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource =
            if speakers.isEmpty {
                "\(conferenceTitle)"
            } else {
                "\(speakers.formatted(.list(type: .and))) · \(conferenceTitle)"
            }
        return DisplayRepresentation(
            title: "\(title)",
            subtitle: subtitle,
            image: thumbnailURL.map { DisplayRepresentation.Image(url: $0) }
        )
    }
}

struct TalkEntityQuery: EntityStringQuery {
    @Dependency private var client: MediaCCCApiClient

    func entities(for identifiers: [TalkEntity.ID]) async throws -> [TalkEntity] {
        // The API has no endpoint that looks up several talks at once, so look them up in parallel.
        try await withThrowingTaskGroup(of: TalkEntity?.self) { group in
            for id in identifiers {
                group.addTask { [client] in
                    do {
                        return TalkEntity(talk: try await client.talk(id: id))
                    } catch let MediaCCCError.httpError(statusCode) where statusCode == 404 {
                        // A talk that was removed from media.ccc.de is left out instead of failing the whole lookup.
                        return nil
                    }
                }
            }
            return try await group.reduce(into: []) { entities, entity in
                if let entity { entities.append(entity) }
            }
        }
    }

    func entities(matching string: String) async throws -> [TalkEntity] {
        try await client.searchTalks(query: string).items.map(TalkEntity.init)
    }

    func suggestedEntities() async throws -> [TalkEntity] {
        try await client.recentTalks().items.prefix(20).map(TalkEntity.init)
    }
}
