import SwiftUI

@MainActor
final class MoneyMapAppDelegate: NSObject, NSApplicationDelegate {
    weak var store: BudgetStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        if store.hasPendingSave { return .terminateCancel }
        guard store.isSaving else { return .terminateNow }
        Task {
            await store.waitForRemoteSaves()
            sender.reply(toApplicationShouldTerminate: !store.hasPendingSave)
        }
        return .terminateLater
    }
}

@main
struct MyWalletApp: App {
    @NSApplicationDelegateAdaptor(MoneyMapAppDelegate.self) private var appDelegate
    @StateObject private var store = BudgetStore()

    var body: some Scene {
        WindowGroup {
            BudgetView()
                .environmentObject(store)
                .frame(minWidth: 920, minHeight: 650)
                .onAppear {
                    appDelegate.store = store
                    store.startPriceWatchMonitoring()
                }
        }
        .windowStyle(.titleBar)
    }
}
