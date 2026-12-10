//
//  AppIntents.swift
//  LucasInTheWind
//
//  Siri / Shortcuts / Spotlight (01 §Glanceables): "Wind at <spot> <day>", "Next kite window",
//  "Open map at <spot>". Answers are built from FactSheets: numbers come from the data.
//

import AppIntents
import CoreSpotlight
import Foundation

struct SpotEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Spot"
    static let defaultQuery = SpotEntityQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(_ spot: Spot) {
        self.init(id: spot.id, name: spot.name)
    }
}

struct SpotEntityQuery: EntityStringQuery {
    @Dependency private var app: AppModel

    func entities(for identifiers: [SpotEntity.ID]) async throws -> [SpotEntity] {
        let app = self.app
        return await MainActor.run { identifiers.compactMap { app.spots.spot(id: $0).map(SpotEntity.init) } }
    }

    func entities(matching string: String) async throws -> [SpotEntity] {
        let app = self.app
        return await MainActor.run {
            app.spots.all.filter { $0.name.localizedStandardContains(string) }.map(SpotEntity.init)
        }
    }

    /// Favourites first, then the spots in the region on the map.
    func suggestedEntities() async throws -> [SpotEntity] {
        let app = self.app
        return await MainActor.run {
            let favourites = app.spots.favouriteSpots
            let nearby = app.spots.all.filter {
                app.map.region.bounds.contains(lat: $0.lat, lon: $0.lon) && !app.spots.isFavourite($0.id)
            }
            return (favourites + nearby).map(SpotEntity.init)
        }
    }
}

enum DayChoice: String, AppEnum {
    case today, tomorrow, dayAfterTomorrow

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Day"
    static let caseDisplayRepresentations: [DayChoice: DisplayRepresentation] = [
        .today: "today",
        .tomorrow: "tomorrow",
        .dayAfterTomorrow: "the day after tomorrow",
    ]

    var offset: Int {
        switch self {
        case .today: 0
        case .tomorrow: 1
        case .dayAfterTomorrow: 2
        }
    }
}

struct WindAtSpotIntent: AppIntent {
    static let title: LocalizedStringResource = "Wind at Spot"
    static let description = IntentDescription("Kite windows, wind and model agreement at a spot for one day.")

    @Parameter(title: "Spot")
    var spot: SpotEntity

    @Parameter(title: "Day", default: .today)
    var day: DayChoice

    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Wind at \(\.$spot) \(\.$day)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await app.glanceables.windSummary(spotID: spot.id, dayOffset: day.offset)
        return .result(value: text, dialog: "\(text)")
    }
}

struct NextKiteWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Kite Window"
    static let description = IntentDescription("The next kite window at your favourite spots.")

    @Dependency private var app: AppModel

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await app.glanceables.nextWindowAnswer()
        return .result(value: text, dialog: "\(text)")
    }
}

/// Opens the map at a spot with its forecast sheet; also what Spotlight runs for a spot result.
struct OpenMapAtSpotIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Map at Spot"

    @Parameter(title: "Spot")
    var target: SpotEntity

    @Dependency private var app: AppModel

    func perform() async throws -> some IntentResult {
        let app = self.app, id = target.id
        await MainActor.run { app.showSpot(id: id) }
        return .result()
    }
}

struct LucasShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WindAtSpotIntent(),
                    phrases: ["Wind at \(\.$spot) in \(.applicationName)",
                              "\(.applicationName) wind at \(\.$spot)"],
                    shortTitle: "Wind at Spot", systemImageName: "wind")
        AppShortcut(intent: NextKiteWindowIntent(),
                    phrases: ["Next kite window in \(.applicationName)",
                              "When can I kite with \(.applicationName)"],
                    shortTitle: "Next Kite Window", systemImageName: "calendar.badge.clock")
        AppShortcut(intent: OpenMapAtSpotIntent(),
                    phrases: ["Open \(\.$target) in \(.applicationName)"],
                    shortTitle: "Open Map at Spot", systemImageName: "map")
    }
}

enum Spotlight {
    /// Donates every spot to Spotlight; selecting one runs OpenMapAtSpotIntent.
    @MainActor
    static func index(_ spots: [Spot]) async {
        try? await CSSearchableIndex.default().indexAppEntities(spots.map(SpotEntity.init))
        LucasShortcuts.updateAppShortcutParameters()
    }
}
