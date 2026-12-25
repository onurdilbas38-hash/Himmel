import SwiftUI

struct MoreView: View {
    @Environment(AppModel.self) private var model
    @State private var denied = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AccuracyView() } label: { Label("Trefferquote", systemImage: "target") }
                    NavigationLink { SourcesView() } label: { Label("Datenquellen", systemImage: "antenna.radiowaves.left.and.right") }
                    Button { model.showPlaces = true } label: { Label("Orte verwalten", systemImage: "mappin.and.ellipse") }
                }
                Section {
                    Toggle("Eiskratzen am Vorabend", isOn: notice(\.frostNotice))
                    if model.settings.frostNotice {
                        Picker("Uhrzeit", selection: $model.settings.frostHour) {
                            ForEach(17..<24, id: \.self) { Text("\($0) Uhr").tag($0) }
                        }
                    }
                    Toggle("Regen in Kürze", isOn: notice(\.rainNotice))
                    Toggle("Amtliche Warnungen", isOn: notice(\.alertNotice))
                    if denied {
                        Text("Mitteilungen sind für Himmel gesperrt. Erlaube sie in den iPhone-Einstellungen.")
                            .font(.footnote)
                            .foregroundStyle(Palette.bad)
                    }
                } header: {
                    Text("Mitteilungen für den gewählten Ort")
                } footer: {
                    Text("Das iPhone entscheidet selbst, wann es Himmel im Hintergrund aktualisiert. Meldungen zu Regen und Unwetter können deshalb zu spät kommen oder fehlen. Lass für Unwetter zusätzlich NINA oder die WarnWetter-App installiert.")
                }
                Section {
                    Stepper("Temperatur: \(Format.whole(model.settings.indoor.temp))°", value: $model.settings.indoor.temp, in: 15...28, step: 1)
                    Stepper("Luftfeuchte: \(Format.whole(model.settings.indoor.humidity)) %", value: $model.settings.indoor.humidity, in: 30...80, step: 5)
                } header: {
                    Text("Bei dir drinnen")
                } footer: {
                    Text("Damit rechnet der Lüftungstipp.")
                }
                Section("Darstellung") {
                    Picker("Design", selection: $model.settings.appearance) {
                        ForEach(Appearance.allCases) { Text($0.name).tag($0) }
                    }
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                } footer: {
                    Text("Himmel sendet nur einen auf etwa 1 km gerundeten Ort an die Wetterdienste. Es gibt keine Werbung und keine Auswertung.")
                }
            }
            .navigationTitle("Mehr")
        }
    }

    /// Beim Einschalten zuerst die Erlaubnis holen
    private func notice(_ path: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings[keyPath: path] }, set: { on in
            guard on else {
                model.settings[keyPath: path] = false
                return
            }
            Task {
                let allowed = await model.allowNotices()
                denied = !allowed
                model.settings[keyPath: path] = allowed
            }
        })
    }
}

struct SourcesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                ForEach(Source.allCases) { source in
                    let status = model.data?.status[source.rawValue]
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name)
                            Text(text(status)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: status?.ok == true ? "checkmark.circle.fill" : status == nil ? "minus.circle" : "exclamationmark.circle.fill")
                            .foregroundStyle(status?.ok == true ? Palette.good : status == nil ? Color.secondary : Palette.bad)
                            .accessibilityLabel(Text(status?.ok == true ? "in Ordnung" : status == nil ? "noch nicht geladen" : "gestört"))
                    }
                }
            } footer: {
                Text("Fällt eine Quelle aus, rechnet Himmel mit den übrigen weiter. Ohne Internet siehst du die letzten Daten mit Uhrzeit.")
            }
            Section("Mehr dazu") {
                Link("Deutscher Wetterdienst", destination: URL(string: "https://www.dwd.de")!)
                Link("Bright Sky", destination: URL(string: "https://brightsky.dev")!)
                Link("Open-Meteo", destination: URL(string: "https://open-meteo.com")!)
                Link("Copernicus Atmosphärendienst", destination: URL(string: "https://atmosphere.copernicus.eu")!)
            }
        }
        .navigationTitle("Datenquellen")
        .refreshable { await model.refresh() }
    }

    private func text(_ status: SourceStatus?) -> String {
        guard let status else { return "Noch nicht geladen" }
        let clock = model.data?.clock ?? .berlin
        return status.ok ? "Zuletzt um \(clock.spoken(status.time))" : status.message ?? "Nicht erreichbar"
    }
}

struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [Place] = []
    @State private var note: String?

    var body: some View {
        NavigationStack {
            List {
                if text.isEmpty {
                    if !model.places.contains(where: \.isCurrent) {
                        Button { choose(Place(name: "Mein Standort", detail: "", lat: 0, lon: 0, isCurrent: true)) } label: {
                            Label("Aktuellen Standort nutzen", systemImage: "location.fill")
                        }
                    }
                    Section("Deine Orte") {
                        ForEach(model.places) { place in
                            Button { choose(place) } label: { row(place, selected: place.id == model.selectedID) }
                                .buttonStyle(.plain)
                        }
                        .onDelete { model.removePlaces(at: $0) }
                        .onMove { model.movePlaces(from: $0, to: $1) }
                    }
                } else {
                    if let note { Text(note).foregroundStyle(.secondary) }
                    ForEach(results) { place in
                        Button { choose(place) } label: { row(place, selected: false) }.buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Ort oder Postleitzahl"))
            .task(id: text) { await search() }
            .navigationTitle("Orte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }

    private func row(_ place: Place, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                if !place.detail.isEmpty { Text(place.detail).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Palette.green) }
        }
        .contentShape(Rectangle())
    }

    private func choose(_ place: Place) {
        model.add(place)
        dismiss()
    }

    private func search() async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else {
            results = []
            note = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        do {
            let found = try await OpenMeteo.search(query)
            guard !Task.isCancelled else { return }
            results = found
            note = found.isEmpty ? "Kein Ort gefunden." : nil
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            note = "Die Ortssuche ist gerade nicht erreichbar."
        }
    }
}

struct AccuracyView: View {
    @Environment(AppModel.self) private var model
    @State private var report: AccuracyReport?
    @State private var lead = 1
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                Picker("Vorhersage", selection: $lead) {
                    Text("1 Tag vorher").tag(1)
                    Text("3 Tage vorher").tag(3)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Verglichen wird, was die Modelle in den letzten 30 Tagen angesagt haben, mit den Messungen der DWD-Station bei \(place.name).")
            }
            if let report {
                let scores = report.scores.filter { $0.lead == lead }.sorted { ($0.percent, -$0.tempError) > ($1.percent, -$1.tempError) }
                let best = report.best(lead: lead)
                ForEach(scores) { score in
                    Section {
                        HStack(alignment: .firstTextBaseline) {
                            Text(score.source.name).font(.headline)
                            if score.id == best?.id {
                                Text("Am besten").font(.caption.weight(.semibold)).foregroundStyle(Palette.good)
                            }
                            Spacer()
                            Text("\(score.percent) %").font(.title2.weight(.semibold)).monospacedDigit()
                        }
                        LabeledContent("Höchstwert auf 2 Grad genau", value: "\(score.tempHits) von \(score.days) Tagen")
                        LabeledContent("Regen richtig angesagt", value: "\(score.rainHits) von \(score.rainDays) Tagen")
                        LabeledContent("Mittlere Abweichung", value: "\(Format.decimal(score.tempError))°")
                        LabeledContent("Tendenz", value: tendency(score.bias))
                    }
                }
                Section {} footer: {
                    Text("Himmel mischt mehrere Modelle und gleicht sie mit der Messstation ab. Die Zahlen gelten für die einzelnen Modelle vor diesem Abgleich. Als Regentag zählt ein Tag ab 0,5 mm.")
                }
            } else if let problem {
                Section {
                    Text(problem)
                    Button("Erneut laden") { Task { await load(force: true) } }
                }
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Die letzten 30 Tage werden verglichen")
                }
            }
        }
        .navigationTitle("Trefferquote")
        .task { await load(force: false) }
        .refreshable { await load(force: true) }
    }

    private var place: Place { model.data?.place ?? model.place }

    private func tendency(_ bias: Double) -> String {
        abs(bias) < 0.3 ? "ausgewogen" : "\(Format.decimal(abs(bias)))° zu \(bias > 0 ? "warm" : "kalt")"
    }

    private func load(force: Bool) async {
        problem = nil
        let place = place
        guard place.isKnown else {
            problem = "Dein Standort ist noch nicht bekannt."
            return
        }
        let key = "accuracy-\(place.latText)-\(place.lonText)"
        if report == nil { report = Store.load(AccuracyReport.self, key) }
        if !force, let report, Date().timeIntervalSince(report.made) < 12 * 3600 { return }
        do {
            let new = try await Accuracy.report(place: place, timeZone: model.data?.timeZone ?? "Europe/Berlin", now: Date())
            Store.save(new, key)
            report = new
        } catch {
            if report == nil {
                problem = "Der Vergleich ist gerade nicht möglich. Außerhalb Deutschlands fehlen die Messwerte."
            }
        }
    }
}
