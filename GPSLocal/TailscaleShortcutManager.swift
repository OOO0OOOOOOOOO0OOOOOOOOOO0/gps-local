import Foundation
import UIKit

@MainActor
public final class TailscaleShortcutManager {
    public static let shared = TailscaleShortcutManager()

    private var completionHandler: ((Bool) -> Void)?

    private init() {}

    public func runShortcut(named shortcutName: String, completion: @escaping (Bool) -> Void) {
        self.completionHandler = completion

        let successURL = "gpslocal://shortcut-done"
        let errorURL = "gpslocal://shortcut-error"

        var components = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")
        components?.queryItems = [
            URLQueryItem(name: "name", value: shortcutName),
            URLQueryItem(name: "x-success", value: successURL),
            URLQueryItem(name: "x-error", value: errorURL)
        ]

        guard let url = components?.url else {
            completion(false)
            return
        }

        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { success in
                if !success {
                    self.completionHandler?(false)
                    self.completionHandler = nil
                }
            }
        } else {
            completion(false)
            self.completionHandler = nil
        }
    }

    public func handleURL(_ url: URL) {
        guard url.scheme == "gpslocal" else { return }

        let host = url.host()
        switch host {
        case "shortcut-done":
            completionHandler?(true)
            completionHandler = nil
        case "shortcut-error":
            completionHandler?(false)
            completionHandler = nil
        default:
            break
        }
    }
}
