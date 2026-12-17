import SwiftUI

@main
struct DroidAdbDoctorApp: App {
    @StateObject private var vm = AppViewModel()

    var body: some Scene {
        WindowGroup("DroidAdbDoctor \(AppMetadata.versionBadge)") {
            RootDashboardView(vm: vm)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
