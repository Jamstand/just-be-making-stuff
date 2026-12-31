import SwiftUI

@main
struct OverheardApp: App {
    @State private var model: AppModel

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-reset") { SharedStore.clear() }
        #endif
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if CommandLine.arguments.contains("-gallery") { WidgetGallery() } else { RootView(model: model) }
            #else
            RootView(model: model)
            #endif
        }
    }
}

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if model.session == nil { WelcomeView(model: model) } else { FeedView(model: model) }
        }
        .tint(.tomato)
        .foregroundStyle(Color.ink)
        .task(id: "\(phase == .active) \(model.session?.token ?? "")") {
            if phase == .active, model.session != nil { await model.watch() }
        }
        .alert("Overheard", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.alert ?? "")
        }
    }
}
