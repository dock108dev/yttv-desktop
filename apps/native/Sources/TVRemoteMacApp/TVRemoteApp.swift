import SwiftUI
import TVRemoteMac

@main
struct TVRemoteApp: App {
    var body: some Scene {
        Window("TV Remote", id: "remote") {
            MacRootView()
                .frame(minWidth: 680, minHeight: 490)
        }
        .defaultSize(width: 960, height: 610)
    }
}
