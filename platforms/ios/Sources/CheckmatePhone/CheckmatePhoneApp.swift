import CheckmatePhoneBoard
import SwiftUI

@main
struct CheckmatePhoneApp: App {
    init() {
        installPhoneCoachKeys()
    }

    var body: some Scene {
        WindowGroup {
            PracticeBoardView()
        }
    }
}
