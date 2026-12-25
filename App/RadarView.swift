import MapKit
import SwiftUI

struct RadarView: View {
    @Environment(AppModel.self) private var model
    @State private var film: RadarFilm?
    @State private var index = 0
    @State private var playing = false
    @State private var message: String?
    @State private var filmPlace: String?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                RadarMap(center: place, film: film, index: index).ignoresSafeArea(edges: .top)
                controls.padding(12)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { PlaceButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Aktualisieren", systemImage: "arrow.clockwise") { Task { await load() } }
                }
            }
        }
        // Ein neuer Ort startet das Laden neu, danach alle fünf Minuten.
        .task(id: place.id + place.latText + place.lonText) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(300))
            }
        }
        .task(id: playing) {
            while playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(index + 1 == film?.images.count ? 1200 : 380))
                guard !Task.isCancelled, let count = film?.images.count, count > 0 else { return }
                index = (index + 1) % count
            }
        }
        .onDisappear { playing = false }
    }

    private var place: Place { model.data?.place ?? model.place }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let film, film.times.indices.contains(index) {
                let clock = model.data?.clock ?? .berlin
                HStack {
                    Text(clock.time(film.times[index])).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(film.times[index] > film.issued ? "Vorschau" : "Gemessen").foregroundStyle(.secondary)
                    Spacer()
                    Button("Jetzt") {
                        playing = false
                        index = film.index(at: Date())
                    }
                    .buttonStyle(.bordered)
                    Button(playing ? "Anhalten" : "Abspielen", systemImage: playing ? "pause.fill" : "play.fill") {
                        playing.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderedProminent)
                }
                Slider(value: slider, in: 0...Double(max(1, film.times.count - 1)), step: 1)
                    .accessibilityLabel(Text("Zeitpunkt"))
                    .accessibilityValue(Text(clock.time(film.times[index])))
                legend
            } else if let message {
                Text(message)
                Button("Erneut laden") { Task { await load() } }.buttonStyle(.bordered)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Radar wird geladen")
                }
            }
        }
        .font(.subheadline)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var slider: Binding<Double> {
        Binding(get: { Double(index) }, set: { value in
            playing = false
            index = Int(value)
        })
    }

    private var legend: some View {
        HStack(spacing: 4) {
            ForEach(Array(RadarImage.steps.enumerated()), id: \.offset) { _, step in
                Rectangle()
                    .fill(Color(red: Double(step.color.r) / 255, green: Double(step.color.g) / 255, blue: Double(step.color.b) / 255))
                    .frame(height: 6)
            }
        }
        .clipShape(Capsule())
        .overlay(alignment: .bottomLeading) { Text("leicht").offset(y: 16) }
        .overlay(alignment: .bottomTrailing) { Text("extrem").offset(y: 16) }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.bottom, 14)
        .accessibilityHidden(true)
    }

    private func load() async {
        let place = place
        guard place.isKnown else { return }
        if filmPlace != place.id {
            film = nil
            message = nil
        }
        do {
            let new = try await RadarFilm.load(around: place)
            guard !Task.isCancelled else { return }
            let first = film == nil
            film = new
            filmPlace = place.id
            message = nil
            if first || index >= new.times.count { index = new.index(at: Date()) }
        } catch {
            guard !Task.isCancelled, film == nil else { return }
            if case DataError.empty = error {
                message = "Hier gibt es kein Radar. Der Deutsche Wetterdienst deckt nur Deutschland und die Nachbargebiete ab."
            } else {
                message = "Das Radar ist gerade nicht erreichbar."
            }
        }
    }
}

/// Fertig gezeichnete Radarbilder
struct RadarFilm {
    var images: [CGImage]
    var times: [Date]
    var issued: Date
    var rect: MKMapRect

    func index(at date: Date) -> Int { times.lastIndex { $0 <= date } ?? 0 }

    static func load(around place: Place) async throws -> RadarFilm {
        let movie = try await BrightSky.radarMap(around: place)
        let film = await Task.detached(priority: .userInitiated) { render(movie, place: place) }.value
        guard !film.images.isEmpty else { throw DataError.format }
        return film
    }

    private static func render(_ movie: RadarMovie, place: Place) -> RadarFilm {
        let layout = RadarImage(movie: movie, center: place)
        var images: [CGImage] = [], times: [Date] = []
        for frame in movie.frames {
            guard let image = image(layout.pixels(frame), width: layout.width, height: layout.height) else { continue }
            images.append(image)
            times.append(frame.time)
        }
        let world = MKMapSize.world
        let rect = MKMapRect(x: layout.minX * world.width, y: layout.minY * world.height,
                             width: (layout.maxX - layout.minX) * world.width,
                             height: (layout.maxY - layout.minY) * world.height)
        return RadarFilm(images: images, times: times, issued: movie.issued, rect: rect)
    }

    private static func image(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

final class RadarOverlay: NSObject, MKOverlay {
    let boundingMapRect: MKMapRect
    let coordinate: CLLocationCoordinate2D

    init(rect: MKMapRect) {
        boundingMapRect = rect
        coordinate = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
    }
}

final class RadarRenderer: MKOverlayRenderer {
    private let lock = NSLock()
    private var current: CGImage?

    func show(_ image: CGImage?) {
        lock.lock()
        let changed = current !== image
        current = image
        lock.unlock()
        if changed { setNeedsDisplay() }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        lock.lock()
        let image = current
        lock.unlock()
        guard let image else { return }
        let area = rect(for: overlay.boundingMapRect)
        context.interpolationQuality = .low
        context.translateBy(x: area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: area.width, height: area.height))
    }
}

struct RadarMap: UIViewRepresentable {
    var center: Place
    var film: RadarFilm?
    var index: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        let spot = "\(center.latText),\(center.lonText)"
        if coordinator.spot != spot {
            coordinator.spot = spot
            let coordinate = CLLocationCoordinate2D(latitude: center.lat, longitude: center.lon)
            map.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: 130_000, longitudinalMeters: 130_000), animated: false)
            map.removeAnnotations(map.annotations)
            let pin = MKPointAnnotation()
            pin.coordinate = coordinate
            pin.title = center.name
            map.addAnnotation(pin)
        }
        let image = film.flatMap { $0.images.indices.contains(index) ? $0.images[index] : nil }
        if let film {
            if let overlay = coordinator.overlay, abs(overlay.boundingMapRect.midX - film.rect.midX) < 1, abs(overlay.boundingMapRect.midY - film.rect.midY) < 1 {
                coordinator.image = image
                coordinator.renderer?.show(image)
            } else {
                map.removeOverlays(map.overlays)
                coordinator.renderer = nil
                coordinator.image = image
                let overlay = RadarOverlay(rect: film.rect)
                coordinator.overlay = overlay
                map.addOverlay(overlay, level: .aboveRoads)
            }
        } else if coordinator.overlay != nil {
            map.removeOverlays(map.overlays)
            coordinator.overlay = nil
            coordinator.renderer = nil
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var spot = ""
        var overlay: RadarOverlay?
        var renderer: RadarRenderer?
        var image: CGImage?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let renderer = RadarRenderer(overlay: overlay)
            renderer.show(image)
            self.renderer = renderer
            return renderer
        }
    }
}
