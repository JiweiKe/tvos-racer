// 改动记录：2026-12-24 新建 tvOS 赛车游戏 App 入口，禁用 idle timer 防屏保
import SwiftUI
import UIKit

@main
struct RacerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }
}
