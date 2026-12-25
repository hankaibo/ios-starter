import SwiftUI

@main
struct DemoApp: App {
    @State private var model = DemoAppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task {
                    await model.bootstrap()
                }
        }
    }
}