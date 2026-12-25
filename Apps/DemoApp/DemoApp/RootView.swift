import SwiftUI

struct RootView: View {
    @Environment(DemoAppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            ItemsTabView()
                .tabItem { Label("条目", systemImage: "checklist") }
            AccountTabView()
                .tabItem { Label("账户", systemImage: "person.crop.circle") }
            ToolsTabView()
                .tabItem { Label("工具", systemImage: "camera.viewfinder") }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active,
                  model.auth.isAuthenticated,
                  model.workspace.currentTenantId != nil else { return }
            Task { await model.syncNow() }
        }
    }
}