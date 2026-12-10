//
//  MapView.swift
//  LucasInTheWind
//

import MapLibre
import SwiftUI
import UIKit

/// Style and terrain sources for one data mode (04 §Map composition).
struct MapConfiguration: Equatable {
    let styleURL: URL
    /// Terrarium tile template for the `raster-dem` hillshade source.
    let demTileTemplate: String
    /// Points per DEM tile. Fixture mode only has z12 tiles, so a small tile size makes MapLibre
    /// request z12 even at the zoom that fits the whole region (MapLibre picks tile zoom from tile size).
    let demTileSize: Double
    let initialBounds: BoundingBox

    static let liveStyleURL = URL(string: "https://tiles.openfreemap.org/styles/liberty")!
    static let liveDEMTemplate = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"

    /// `nil` in Fixture mode if the bundled style or fixtures are missing (never falls back to the network).
    static func make(for environment: AppEnvironment, region: Region) -> MapConfiguration? {
        switch environment {
        case .live:
            return MapConfiguration(styleURL: liveStyleURL, demTileTemplate: liveDEMTemplate,
                                    demTileSize: 256, initialBounds: region.bounds)
        case .fixtures:
            guard let style = Bundle.main.url(forResource: "FixtureStyle", withExtension: "json"),
                  let fixtures = FixtureBundle.url() else { return nil }
            let terrain = fixtures.appending(path: "terrain").absoluteString
            return MapConfiguration(styleURL: style, demTileTemplate: terrain + "/{z}/{x}/{y}.png",
                                    demTileSize: 64, initialBounds: region.bounds)
        }
    }
}

/// A spot drawn on the map.
struct SpotMarker: Equatable, Sendable {
    let id: String
    let lat: Double
    let lon: Double
    let isFavourite: Bool
}

/// MLNMapView with the hillshade and the slope-wind image overlay.
struct SlopeWindMapView: UIViewRepresentable {
    let configuration: MapConfiguration
    let overlay: OverlayImage?
    let tileRange: TileRange?
    let hillshadeOn: Bool
    let overlayOpacity: Double
    /// The tapped point whose sheet is open (shown as a marker).
    var selection: CLLocationCoordinate2D?
    /// Called with the coordinate of a single tap, and the spot's id when a spot marker was tapped.
    var onTap: (CLLocationCoordinate2D, String?) -> Void = { _, _ in }
    /// Called with the coordinate of a long press ("Add spot here").
    var onLongPress: (CLLocationCoordinate2D) -> Void = { _ in }
    /// Called with the map centre after the camera stops moving.
    var onCameraChange: (CLLocationCoordinate2D) -> Void = { _ in }
    /// Spots drawn as markers.
    var spots: [SpotMarker] = []
    /// The region to frame; the camera moves when its id changes.
    var region: Region? = nil

    func makeCoordinator() -> MapCoordinator {
        MapCoordinator(configuration: configuration)
    }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: configuration.styleURL)
        map.delegate = context.coordinator
        map.logoView.isHidden = true
        map.minimumZoomLevel = 7
        // Keep the attribution button visible above the bottom controls (02 §C).
        map.attributionButtonPosition = .bottomRight
        map.attributionButtonMargins = CGPoint(x: 12, y: 250)
        context.coordinator.mapView = map
        context.coordinator.installTapRecognizer(on: map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onLongPress = onLongPress
        context.coordinator.onCameraChange = onCameraChange
        context.coordinator.showSelection(selection)
        context.coordinator.frame(region)
        context.coordinator.showSpots(spots)
        context.coordinator.update(overlay: overlay, tileRange: tileRange,
                                   hillshadeOn: hillshadeOn, overlayOpacity: overlayOpacity)
    }
}

@MainActor
final class MapCoordinator: NSObject {
    enum ID {
        static let dem = "terrain-dem"
        static let hillshade = "terrain-hillshade"
        static let overlaySource = "slopewind"
        static let overlayLayer = "slopewind-layer"
        static let spotsSource = "spots"
        static let spotsLayer = "spots-layer"
    }

    weak var mapView: MLNMapView?
    var onTap: (CLLocationCoordinate2D, String?) -> Void = { _, _ in }
    var onLongPress: (CLLocationCoordinate2D) -> Void = { _ in }
    var onCameraChange: (CLLocationCoordinate2D) -> Void = { _ in }
    private var selectionMarker: MLNPointAnnotation?
    private var spots: [SpotMarker] = []
    private var framedRegionID: String?
    private let configuration: MapConfiguration
    private var styleLoaded = false
    private var cameraPlaced = false
    private var overlay: OverlayImage?
    private var tileRange: TileRange?
    private var hillshadeOn = true
    private var overlayOpacity = 0.7
    private var shownHash: String?

    init(configuration: MapConfiguration) {
        self.configuration = configuration
    }

    func update(overlay: OverlayImage?, tileRange: TileRange?, hillshadeOn: Bool, overlayOpacity: Double) {
        self.overlay = overlay
        self.tileRange = tileRange
        self.hillshadeOn = hillshadeOn
        self.overlayOpacity = overlayOpacity
        apply()
    }

    /// A single tap that waits for the map's own double-tap (zoom) to fail first.
    func installTapRecognizer(on map: MLNMapView) {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        for recognizer in map.gestureRecognizers ?? [] {
            if let other = recognizer as? UITapGestureRecognizer, other.numberOfTapsRequired == 2 {
                tap.require(toFail: other)
            }
        }
        map.addGestureRecognizer(tap)
        map.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:))))
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let map = mapView else { return }
        let point = recognizer.location(in: map)
        // A finger-sized box around the tap finds spot markers.
        let box = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
        let spotID = map.visibleFeatures(in: box, styleLayerIdentifiers: [ID.spotsLayer])
            .compactMap { $0.attribute(forKey: "id") as? String }.first
        if let spotID, let spot = spots.first(where: { $0.id == spotID }) {
            onTap(CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon), spotID)
        } else {
            onTap(map.convert(point, toCoordinateFrom: map), nil)
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let map = mapView else { return }
        onLongPress(map.convert(recognizer.location(in: map), toCoordinateFrom: map))
    }

    /// Moves the camera to a region the first time its id is seen.
    func frame(_ region: Region?) {
        guard let region, region.id != framedRegionID, styleLoaded, let map = mapView else { return }
        framedRegionID = region.id
        let b = region.bounds
        map.setVisibleCoordinateBounds(
            MLNCoordinateBoundsMake(CLLocationCoordinate2D(latitude: b.south, longitude: b.west),
                                    CLLocationCoordinate2D(latitude: b.north, longitude: b.east)),
            edgePadding: UIEdgeInsets(top: 110, left: 12, bottom: 220, right: 12), animated: true, completionHandler: nil)
    }

    /// Spots as a circle layer above the overlay (favourites in gold). No glyphs needed, so it works offline.
    func showSpots(_ markers: [SpotMarker]) {
        guard markers != spots || styleLoaded && mapView?.style?.source(withIdentifier: ID.spotsSource) == nil else { return }
        spots = markers
        guard styleLoaded, let style = mapView?.style else { return }
        let features = markers.map { marker -> MLNPointFeature in
            let feature = MLNPointFeature()
            feature.coordinate = CLLocationCoordinate2D(latitude: marker.lat, longitude: marker.lon)
            feature.attributes = ["id": marker.id, "favourite": marker.isFavourite]
            return feature
        }
        if let source = style.source(withIdentifier: ID.spotsSource) as? MLNShapeSource {
            source.shape = MLNShapeCollectionFeature(shapes: features)
        } else {
            let source = MLNShapeSource(identifier: ID.spotsSource, features: features, options: nil)
            style.addSource(source)
            let layer = MLNCircleStyleLayer(identifier: ID.spotsLayer, source: source)
            layer.circleRadius = NSExpression(forConstantValue: 6)
            layer.circleColor = NSExpression(forConditional: NSPredicate(format: "favourite == YES"),
                                             trueExpression: NSExpression(forConstantValue: UIColor.systemYellow),
                                             falseExpression: NSExpression(forConstantValue: UIColor.white))
            layer.circleStrokeColor = NSExpression(forConstantValue: UIColor.darkGray)
            layer.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(layer)
        }
    }

    func showSelection(_ coordinate: CLLocationCoordinate2D?) {
        guard let map = mapView else { return }
        if let marker = selectionMarker {
            if let coordinate, marker.coordinate.latitude == coordinate.latitude,
               marker.coordinate.longitude == coordinate.longitude { return }
            map.removeAnnotation(marker)
            selectionMarker = nil
        }
        guard let coordinate else { return }
        let marker = MLNPointAnnotation()
        marker.coordinate = coordinate
        map.addAnnotation(marker)
        selectionMarker = marker
    }

    private func apply() {
        guard styleLoaded, let style = mapView?.style else { return }
        style.layer(withIdentifier: ID.hillshade)?.isVisible = hillshadeOn

        guard let overlay, let tileRange else {
            style.layer(withIdentifier: ID.overlayLayer)?.isVisible = false
            return
        }
        let quad = MLNCoordinateQuadMake(
            CLLocationCoordinate2D(latitude: tileRange.north, longitude: tileRange.west),
            CLLocationCoordinate2D(latitude: tileRange.south, longitude: tileRange.west),
            CLLocationCoordinate2D(latitude: tileRange.south, longitude: tileRange.east),
            CLLocationCoordinate2D(latitude: tileRange.north, longitude: tileRange.east)
        )
        let image = UIImage(cgImage: overlay.image)
        if let source = style.source(withIdentifier: ID.overlaySource) as? MLNImageSource {
            if shownHash != overlay.hash { source.image = image }
            source.coordinates = quad
        } else {
            let source = MLNImageSource(identifier: ID.overlaySource, coordinateQuad: quad, image: image)
            style.addSource(source)
            let layer = MLNRasterStyleLayer(identifier: ID.overlayLayer, source: source)
            if let hillshade = style.layer(withIdentifier: ID.hillshade) {
                style.insertLayer(layer, above: hillshade)
            } else {
                insertBelowLabels(layer, in: style)
            }
        }
        shownHash = overlay.hash
        if let layer = style.layer(withIdentifier: ID.overlayLayer) as? MLNRasterStyleLayer {
            layer.isVisible = true
            layer.rasterOpacity = NSExpression(forConstantValue: overlayOpacity)
        }
    }

    /// Below the first symbol (label) layer, or on top when the style has none (the fixture style).
    private func insertBelowLabels(_ layer: MLNStyleLayer, in style: MLNStyle) {
        if let firstSymbol = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
            style.insertLayer(layer, below: firstSymbol)
        } else {
            style.addLayer(layer)
        }
    }

    fileprivate func styleDidLoad(_ style: MLNStyle, in mapView: MLNMapView) {
        let dem = MLNRasterDEMSource(identifier: ID.dem, tileURLTemplates: [configuration.demTileTemplate], options: [
            .maximumZoomLevel: 12,
            .tileSize: configuration.demTileSize,
            .demEncoding: MLNDEMEncoding.terrarium.rawValue,
        ])
        style.addSource(dem)
        let hillshade = MLNHillshadeStyleLayer(identifier: ID.hillshade, source: dem)
        hillshade.hillshadeExaggeration = NSExpression(forConstantValue: 0.5)
        insertBelowLabels(hillshade, in: style)

        if !cameraPlaced {
            let b = configuration.initialBounds
            let bounds = MLNCoordinateBoundsMake(CLLocationCoordinate2D(latitude: b.south, longitude: b.west),
                                                 CLLocationCoordinate2D(latitude: b.north, longitude: b.east))
            mapView.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 110, left: 12, bottom: 220, right: 12),
                                               animated: false, completionHandler: nil)
            cameraPlaced = true
            framedRegionID = nil
        }
        styleLoaded = true
        shownHash = nil
        apply()
        let pending = spots
        spots = []
        showSpots(pending)
    }
}

extension MapCoordinator: @preconcurrency MLNMapViewDelegate {
    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        styleDidLoad(style, in: mapView)
    }

    func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
        onCameraChange(mapView.centerCoordinate)
    }
}
