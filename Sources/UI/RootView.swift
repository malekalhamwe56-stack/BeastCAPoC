import SwiftUI

/// What the glasses should show.
enum ScreenContent: Hashable {
    case cinema
    case mirror     // the phone screen, mirrored by iOS (web and other apps)
    case patterns
}

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView(selection: $model.screenContent) {
            CinemaView(model: model)
                .tabItem { Label("السينما", systemImage: "film") }
                .tag(ScreenContent.cinema)
            WebTab()
                .tabItem { Label("يوتيوب", systemImage: "play.rectangle") }
                .tag(ScreenContent.mirror)
            ControlView(model: model)
                .tabItem { Label("معايرة", systemImage: "eyedropper") }
                .tag(ScreenContent.patterns)
        }
        .onChange(of: model.screenContent) { _, content in
            if content != .cinema { model.cinema.pause() }
        }
    }
}
