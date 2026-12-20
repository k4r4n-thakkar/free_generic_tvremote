import Foundation

enum RemoteCommand: Equatable {
    case power
    case powerOn
    case powerOff
    case volumeUp
    case volumeDown
    case mute
    case channelUp
    case channelDown
    case up
    case down
    case left
    case right
    case ok
    case back
    case home
    case menu
    case exit
    case info
    case input
    case play
    case pause
    case stop
    case rewind
    case fastForward
    case digit(Int)
    case colorRed
    case colorGreen
    case colorYellow
    case colorBlue
    case pointerMove(dx: Int, dy: Int)
    case pointerClick
    case pointerScroll(dx: Int, dy: Int)
    case text(String)
    case enter
    case backspace
    case launchApp(String)

    var title: String {
        switch self {
        case .power: return "Power"
        case .powerOn: return "Power On"
        case .powerOff: return "Power Off"
        case .volumeUp: return "Vol +"
        case .volumeDown: return "Vol −"
        case .mute: return "Mute"
        case .channelUp: return "CH +"
        case .channelDown: return "CH −"
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .ok: return "OK"
        case .back: return "Back"
        case .home: return "Home"
        case .menu: return "Menu"
        case .exit: return "Exit"
        case .info: return "Info"
        case .input: return "Input"
        case .play: return "Play"
        case .pause: return "Pause"
        case .stop: return "Stop"
        case .rewind: return "Rewind"
        case .fastForward: return "Fast Forward"
        case .digit(let n): return "\(n)"
        case .colorRed: return "Red"
        case .colorGreen: return "Green"
        case .colorYellow: return "Yellow"
        case .colorBlue: return "Blue"
        case .pointerMove: return "Pointer"
        case .pointerClick: return "Click"
        case .pointerScroll: return "Scroll"
        case .text(let value): return value
        case .enter: return "Enter"
        case .backspace: return "Backspace"
        case .launchApp(let id): return id
        }
    }

    var pointerButtonName: String? {
        switch self {
        case .up: return "UP"
        case .down: return "DOWN"
        case .left: return "LEFT"
        case .right: return "RIGHT"
        case .ok: return "ENTER"
        case .back: return "BACK"
        case .home: return "HOME"
        case .menu: return "MENU"
        case .exit: return "EXIT"
        case .info: return "INFO"
        case .play: return "PLAY"
        case .pause: return "PAUSE"
        case .stop: return "STOP"
        case .rewind: return "REWIND"
        case .fastForward: return "FASTFORWARD"
        case .digit(let n) where (0...9).contains(n): return "\(n)"
        case .colorRed: return "RED"
        case .colorGreen: return "GREEN"
        case .colorYellow: return "YELLOW"
        case .colorBlue: return "BLUE"
        case .volumeUp: return "VOLUMEUP"
        case .volumeDown: return "VOLUMEDOWN"
        case .mute: return "MUTE"
        case .channelUp: return "CHANNELUP"
        case .channelDown: return "CHANNELDOWN"
        default: return nil
        }
    }
}
