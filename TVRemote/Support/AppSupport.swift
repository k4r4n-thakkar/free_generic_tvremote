import Foundation

enum AppSupport {
    static let email = "karan.thakkar@yahoo.com"
    static let appName = "Free TV Remote"
    static let copyright = "Copyright © 2026 Free TV Remote. All rights reserved."

    static let privacyPolicyURL = URL(string: "https://free-tv-remote.pages.dev/privacy-policy")!
    static let supportURL = URL(string: "https://free-tv-remote.pages.dev/support")!

    static var mailtoURL: URL? {
        URL(string: "mailto:\(email)?subject=Free%20TV%20Remote%20Support")
    }

    static let privacyPolicy = """
    Free TV Remote does not create accounts, show ads, or send analytics.

    The app talks only to TVs on your local Wi-Fi after you allow Local Network access. On a supported Roku TV, private listening plays that TV’s sound on this phone. The app does not record or upload that audio. Pairing keys stay on this device in the Keychain. Saved TV names, IP addresses, and the last TV you connected to stay in the app’s local storage so the app can reconnect when you open it.

    The app does not collect, sell, or share personal data with the developer or any third party. Uninstalling the app deletes this on-device data.

    Questions: \(email)
    """

    static let disclaimer = """
    Free TV Remote is an independent app. It is not affiliated with, endorsed by, or sponsored by any television manufacturer. Product names are used only to describe compatibility.
    """
}
