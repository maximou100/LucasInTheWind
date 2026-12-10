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
        }
    }

    private func row(_ record: RegionRecord) -> some View {
        let size = record.region.sizeKm
        let active = record.id == app.regions.activeID
        return Button {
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
                    Text("\(Int(size.width.rounded())) × \(Int(size.height.rounded())) km · \(status(record))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
        }
        .tint(.primary)
        .accessibilityIdentifier("region.\(record.id)")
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
            if record.download != nil {
                Button("Remove download", role: .destructive) {
                    Task { await offline.removeDownload(record.id) }
                }
            } else if offline.isAvailable, !offline.isDownloading(record.id) {
                Button("Download") { confirmDownload = record }
                    .tint(.blue)
            }
            if !active, record.download == nil {
                Button("Delete", role: .destructive) { app.regions.remove(record.id) }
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

    private func status(_ record: RegionRecord) -> String {
        if let download = record.download {
            return "offline · \(download.bytes.formatted(.byteCount(style: .file)))"
        }
        return offline.isDownloading(record.id) ? "downloading…" : "online only"
    }
}
