import BackgroundTasks
import SwiftUI
import UserNotifications
import WidgetKit

@main
struct HimmelApp: App {
    static let refreshID = "de.onurdilbas.wetter.refresh"

    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Palette.green)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: model.becameActive()
                    case .background: Self.scheduleRefresh()
                    default: break
                    }
                }
        }
        .backgroundTask(.appRefresh(Self.refreshID)) {
            await Self.scheduleRefresh()
            await model.backgroundRefresh()
        }
    }

    @MainActor
    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshID)
        request.earliestBeginDate = Date().addingTimeInterval(20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

enum AppTab: Hashable { case today, radar, nature, more }

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Wetter", systemImage: "cloud.sun.fill", value: AppTab.today) { TodayView() }
            Tab("Radar", systemImage: "cloud.rain.fill", value: AppTab.radar) { RadarView() }
            Tab("Umwelt", systemImage: "leaf.fill", value: AppTab.nature) { NatureView() }
            Tab("Mehr", systemImage: "ellipsis", value: AppTab.more) { MoreView() }
        }
        .sheet(isPresented: $model.showPlaces) { PlacesView() }
        .onOpenURL { model.open($0) }
    }
}
