import Foundation

struct TVAppItem: Identifiable, Hashable {
    var id: String
    var name: String
    var symbolName: String

    static let lgPresets: [TVAppItem] = [
        TVAppItem(id: "netflix", name: "Netflix", symbolName: "play.rectangle.fill"),
        TVAppItem(id: "youtube.leanback.v4", name: "YouTube", symbolName: "play.rectangle.on.rectangle.fill"),
        TVAppItem(id: "amazon", name: "Prime Video", symbolName: "film.fill"),
        TVAppItem(id: "com.disney.disneyplus-prod", name: "Disney+", symbolName: "sparkles.tv.fill"),
        TVAppItem(id: "com.apple.appletv", name: "Apple TV", symbolName: "apple.logo"),
        TVAppItem(id: "spotify-beehive", name: "Spotify", symbolName: "music.note"),
        TVAppItem(id: "com.webos.app.livetv", name: "Live TV", symbolName: "antenna.radiowaves.left.and.right"),
        TVAppItem(id: "com.webos.app.hdmi1", name: "HDMI 1", symbolName: "cable.connector"),
        TVAppItem(id: "com.webos.app.hdmi2", name: "HDMI 2", symbolName: "cable.connector"),
        TVAppItem(id: "com.palm.app.settings", name: "Settings", symbolName: "gearshape.fill")
    ]

    static let samsungPresets: [TVAppItem] = [
        TVAppItem(id: "3201907018807", name: "Netflix", symbolName: "play.rectangle.fill"),
        TVAppItem(id: "111299001912", name: "YouTube", symbolName: "play.rectangle.on.rectangle.fill"),
        TVAppItem(id: "3201910019365", name: "Prime Video", symbolName: "film.fill"),
        TVAppItem(id: "3201901017640", name: "Disney+", symbolName: "sparkles.tv.fill"),
        TVAppItem(id: "3201807016597", name: "Apple TV", symbolName: "apple.logo"),
        TVAppItem(id: "3201606009684", name: "Spotify", symbolName: "music.note")
    ]

    static let rokuPresets: [TVAppItem] = [
        TVAppItem(id: "12", name: "Netflix", symbolName: "play.rectangle.fill"),
        TVAppItem(id: "837", name: "YouTube", symbolName: "play.rectangle.on.rectangle.fill"),
        TVAppItem(id: "13", name: "Prime Video", symbolName: "film.fill"),
        TVAppItem(id: "291097", name: "Disney+", symbolName: "sparkles.tv.fill"),
        TVAppItem(id: "551012", name: "Apple TV", symbolName: "apple.logo"),
        TVAppItem(id: "22297", name: "Spotify", symbolName: "music.note")
    ]
}
