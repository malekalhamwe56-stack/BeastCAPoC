import SwiftUI

/// What the glasses should show.
enum ScreenContent: Hashable {
    case cinema
    case mirror     // the phone screen, mirrored by iOS (web and other apps)
    case patterns   // alignment pattern while tuning the colour-fringe correction
}

enum AppTab: Hashable {
    case cinema
    case web
}

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView(selection: $model.tab) {
            CinemaView(model: model)
                .tabItem { Label("السينما", systemImage: "film") }
                .tag(AppTab.cinema)
            WebTab()
                .tabItem { Label("يوتيوب", systemImage: "play.rectangle") }
                .tag(AppTab.web)
        }
        .onChange(of: model.tab) { _, tab in
            if tab != .cinema { model.cinema.pause() }
        }
    }
}
