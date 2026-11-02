import SwiftUI
import UIKit

// For tests: -snapshot 669x951 draws the app once more in a hidden window of that size (the Duo's inner screen, or a
// half of it) and saves it as snapshot-<posture>-<w>x<h>.png in the app's own folder. The simulator shows only the
// screen that is in use, and the hinge cannot be set from outside - this is how the half-open and open layouts are
// looked at in their real size. With -posture half|flat the layout is chosen.
@MainActor
enum Snapshot {
    private static var window: UIWindow?

    static func takeIfAsked(jam: JamModel, meter: LUFSMeter, midi: MIDIControl) {
        guard let text = UserDefaults.standard.string(forKey: "snapshot") else { return }
        let parts = text.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        let size = CGSize(width: parts[0], height: parts[1])
        let delay = UserDefaults.standard.double(forKey: "snapshotDelay")
        DispatchQueue.main.asyncAfter(deadline: .now() + (delay > 0 ? delay : 6)) {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            window.windowLevel = UIWindow.Level(rawValue: -1)   // behind the app's own window
            let host = UIHostingController(rootView: RootView().environment(jam).environment(meter).environment(midi))
            host.view.backgroundColor = .black
            host.safeAreaRegions = []
            window.rootViewController = host
            window.isHidden = false
            self.window = window
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let posture = UserDefaults.standard.string(forKey: "posture") ?? "auto"
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("snapshot-\(posture)-\(Int(size.width))x\(Int(size.height)).png")
                try? image.pngData()?.write(to: url)
                NSLog("JamPlayer: snapshot written to \(url.path)")
                window.isHidden = true
                self.window = nil
            }
        }
    }
}
