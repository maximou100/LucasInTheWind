//
//  RegionsScreen.swift
//  LucasInTheWind
//

import SwiftUI

/// Regions, favourites (auto-refresh) and offline downloads with the storage cap (01 §4).
struct RegionsScreen: View {
    let app: AppModel
    let onOpen: () -> Void

    @State private var confirmDownload: RegionRecord?
    @State private var confirmDelete: RegionRecord?
    @State private var editing: RegionRecord?
    @Environment(\.dismiss) private var dismiss

    private var offline: OfflineManager { app.offline }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(app.regions.records) { record in
                        row(record)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Panning the map to a new area adds a temporary region there; rename, favourite or download it to keep it.")
                        Text(storageText)
                        Text("Favourite regions (up to \(RegionsStore.maximumFavourites)) refresh automatically.")
                        if !offline.isAvailable {
                            Text("Fixture data is bundled with the app and always available offline.")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("storageFooter")
                }
            }
            .navigationTitle("Regions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        app.addRegionAtMapCentre()
                        onOpen()
                    } label: {
                        Label("New region at map centre", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Download for offline?", isPresented: Binding(
                get: { confirmDownload != nil }, set: { if !$0 { confirmDownload = nil } }),
                titleVisibility: .visible, presenting: confirmDownload) { record in
                Button("Download \(offline.estimate(record.region).total.formatted(.byteCount(style: .file)))") {
                    Task { await offline.download(record.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { record in
                let e = offline.estimate(record.region)
                Text("About \(e.total.formatted(.byteCount(style: .file))): map \(e.basemapBytes.formatted(.byteCount(style: .file))), "
                     + "hillshade \(e.hillshadeBytes.formatted(.byteCount(style: .file))), terrain \(e.terrainBytes.formatted(.byteCount(style: .file))), "
                     + "forecasts \(e.forecastBytes.formatted(.byteCount(style: .file))).")
            }
            .confirmationDialog("Delete region?", isPresented: Binding(
                get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                titleVisibility: .visible, presenting: confirmDelete) { record in
                Button("Delete “\(record.region.name)”", role: .destructive) {
                    Task { await app.deleteRegion(record.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { record in
                Text(RegionEditor.deleteMessage(record))
            }
            .sheet(item: $editing) { record in
                RegionEditor(app: app, record: record)
            }
        }
    }

    private func row(_ record: RegionRecord) -> some View {
        let active = record.id == app.regions.activeID
        let canDelete = app.regions.records.count > 1
        return HStack {
            Button {
                app.open(regionID: record.id)
                onOpen()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(record.region.name).foregroundStyle(.primary)
                            if record.isFavourite {
                                Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Favourite")
                            }
                        }
                        Text(details(record))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("regionSize.\(record.id)")
                        if let error = offline.errors[record.id] {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                        if let progress = offline.progress[record.id] {
                            ProgressView(value: progress)
                        }
                    }
                    Spacer()
                    if active {
                        Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("On the map")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("region.\(record.id)")

            Button {
                editing = record
            } label: {
                Image(systemName: "info.circle")
                    .imageScale(.large)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit \(record.region.name)")
            .accessibilityIdentifier("editRegion.\(record.id)")
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = record }
            if canDelete {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = record }
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                app.regions.setFavourite(record.id, !record.isFavourite)
            } label: {
                Label(record.isFavourite ? "Unfavourite" : "Favourite", systemImage: "star")
            }
            .tint(.yellow)
            .disabled(!record.isFavourite && app.regions.favouriteCount >= RegionsStore.maximumFavourites)
        }
        .swipeActions(edge: .trailing) {
            if canDelete {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = record }
            }
            Button("Edit", systemImage: "pencil") { editing = record }
                .tint(.gray)
            if record.download == nil, offline.isAvailable, !offline.isDownloading(record.id) {
                Button("Download", systemImage: "arrow.down.circle") { confirmDownload = record }
                    .tint(.blue)
            }
        }
    }

    private var storageText: String {
        let cap = offline.capBytes.formatted(.byteCount(style: .file))
        let used = app.regions.downloadedBytes
        let usage = used == 0 ? "Nothing downloaded yet. Downloads can use up to \(cap)."
            : "Downloads: \(used.formatted(.byteCount(style: .file))) of \(cap)."
        return usage + " Older downloads of non-favourite regions are removed first when space runs out."
    }

    /// "40 × 40 km · Offline 312 MB", or the estimate when it isn't downloaded.
    private func details(_ record: RegionRecord) -> String {
        let size = record.region.sizeKm
        return "\(Int(size.width.rounded())) × \(Int(size.height.rounded())) km · "
            + RegionEditor.offlineText(record, offline: offline)
            + (record.isDisposable ? " · temporary" : "")
    }
}

/// Rename, favourite, download and delete one region.
struct RegionEditor: View {
    let app: AppModel
    let record: RegionRecord

    @State private var name: String
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    init(app: AppModel, record: RegionRecord) {
        self.app = app
        self.record = record
        _name = State(initialValue: record.region.name)
    }

    private var offline: OfflineManager { app.offline }
    /// The live record, so download and favourite changes show at once.
    private var current: RegionRecord { app.regions.record(record.id) ?? record }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Region name", text: $name)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("regionName")
                }
                Section {
                    Toggle("Favourite", isOn: Binding(
                        get: { current.isFavourite },
                        set: { app.regions.setFavourite(record.id, $0) }))
                        .disabled(!current.isFavourite && app.regions.favouriteCount >= RegionsStore.maximumFavourites)
                    LabeledContent("Area") {
                        let size = current.region.sizeKm
                        Text("\(Int(size.width.rounded())) × \(Int(size.height.rounded())) km")
                    }
                    LabeledContent("Offline size") {
                        Text(Self.offlineText(current, offline: offline))
                    }
                    .accessibilityIdentifier("regionOfflineSize")
                } footer: {
                    Text("Favourite regions (up to \(RegionsStore.maximumFavourites)) refresh automatically.")
                }
                if offline.isAvailable {
                    Section {
                        if current.download != nil {
                            Button("Remove Download", role: .destructive) {
                                Task { await offline.removeDownload(record.id) }
                            }
                        } else if let progress = offline.progress[record.id] {
                            ProgressView("Downloading…", value: progress)
                        } else {
                            Button("Download for Offline (\(offline.estimate(current.region).total.formatted(.byteCount(style: .file))))") {
                                Task { await offline.download(record.id) }
                            }
                        }
                        if let error = offline.errors[record.id] {
                            Text(error).foregroundStyle(.red)
                        }
                    }
                }
                Section {
                    Button("Delete Region", role: .destructive) { confirmDelete = true }
                        .disabled(app.regions.records.count <= 1)
                        .accessibilityIdentifier("deleteRegion")
                } footer: {
                    if app.regions.records.count <= 1 {
                        Text("The last region can’t be deleted.")
                    }
                }
            }
            .navigationTitle("Edit Region")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(trimmedName.isEmpty)
                        .accessibilityIdentifier("saveRegion")
                }
            }
            .confirmationDialog("Delete region?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete “\(current.region.name)”", role: .destructive) {
                    Task {
                        await app.deleteRegion(record.id)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(Self.deleteMessage(current))
            }
        }
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        app.renameRegion(record.id, to: trimmedName)
        dismiss()
    }

    /// "Offline 312 MB" when downloaded, otherwise the estimated download size ("≈ 1.2 GB offline").
    static func offlineText(_ record: RegionRecord, offline: OfflineManager) -> String {
        if let download = record.download {
            return "Offline \(download.bytes.formatted(.byteCount(style: .file)))"
        }
        let estimate = offline.estimate(record.region).total.formatted(.byteCount(style: .file))
        return offline.isDownloading(record.id) ? "Downloading ≈ \(estimate)" : "≈ \(estimate) offline"
    }

    static func deleteMessage(_ record: RegionRecord) -> String {
        if let download = record.download {
            return "Its offline download (\(download.bytes.formatted(.byteCount(style: .file)))) is removed too."
        }
        return "Spots inside it are kept."
    }
}
