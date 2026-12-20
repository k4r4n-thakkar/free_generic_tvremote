import Foundation

enum AppSupport {
    static let email = "karan.thakkar@yahoo.com"
    static let appName = "Free TV Remote"
    static let copyright = "Copyright © 2026 Free TV Remote. All rights reserved."

    static var mailtoURL: URL? {
        URL(string: "mailto:\(email)?subject=Free%20TV%20Remote%20Support")
    }

    static let privacyPolicy = """
    Free TV Remote does not create accounts, show ads, or send analytics.

    The app talks only to TVs on your local Wi-Fi after you allow Local Network access. Pairing keys stay on this device in the Keychain. Saved TV names and IP addresses stay in the app’s local storage.

    The app does not collect, sell, or share personal data with the developer or any third party. Uninstalling the app deletes this on-device data.

    Questions: \(email)
    """

    static let disclaimer = """
    Free TV Remote is an independent app. It is not affiliated with, endorsed by, or sponsored by any television manufacturer. Product names are used only to describe compatibility.
    """
}
