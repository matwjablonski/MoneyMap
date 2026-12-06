import SwiftUI

@main
struct MyWalletApp: App {
    @StateObject private var store = BudgetStore()

    var body: some Scene {
        WindowGroup {
            BudgetView()
                .environmentObject(store)
                .frame(minWidth: 920, minHeight: 650)
        }
        .windowStyle(.titleBar)
    }
}
