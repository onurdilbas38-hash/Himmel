import SwiftUI

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct SectionTitle: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 4)
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct Fact: View {
    var title: String
    var value: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Skala mit Markierung, für Luft, UV und Pollen
struct LevelDots: View {
    var level: Int
    var count: Int
    var color: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(i < level ? color : Palette.track).frame(width: 16, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

struct EmptyCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            if let problem = model.problem {
                VStack(alignment: .leading, spacing: 12) {
                    Text(problem)
                    HStack {
                        Button("Erneut laden") { Task { await model.refresh() } }.buttonStyle(.borderedProminent)
                        Button("Ort wählen") { model.showPlaces = true }.buttonStyle(.bordered)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Wetterdaten werden geladen")
                }
            }
        }
    }
}

/// Ortsname oben, tippen öffnet die Ortsliste
struct PlaceButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.showPlaces = true } label: {
            HStack(spacing: 5) {
                if model.place.isCurrent { Image(systemName: "location.fill").font(.caption) }
                Text(model.data?.place.name ?? model.place.name).font(.headline)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
        }
        .accessibilityLabel(Text("Ort: \(model.data?.place.name ?? model.place.name)"))
        .accessibilityHint(Text("Ort wechseln"))
    }
}
