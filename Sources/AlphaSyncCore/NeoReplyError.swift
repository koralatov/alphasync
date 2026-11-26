import Foundation

/// Keep rejected commands identifiable without recording file contents or passwords.
struct NeoReplyError: Error, LocalizedError, Equatable, Sendable {
    let request: UInt8
    let reply: UInt8
    let applet: UInt16?
    let parameterDetail: UInt32?

    init(request message: NeoMessage, reply response: NeoMessage) {
        request = message.command
        reply = response.command
        parameterDetail = reply == 0x90 ? try? response.argument(at: 1, width: 4) : nil
        switch request {
        case 0x0c, 0x13, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f:
            applet = (try? message.argument(at: 5, width: 2)).map { UInt16($0) }
        default:
            applet = nil
        }
    }

    var errorDescription: String? {
        let target = applet.map { String(format: " for applet 0x%04X", Int($0)) } ?? ""
        var message = String(format: "The Neo could not complete request 0x%02X", Int(request)) + target +
            String(format: " (reply 0x%02X).", Int(reply))
        if let parameterDetail, parameterDetail != 0 {
            message += String(format: "  Neo detail: 0x%08X.", parameterDetail)
        }
        if request == 0x1e && reply == 0x90 {
            return message + "  The Neo rejected the file attributes."
        }
        return message + "  Reconnect it and try again."
    }
}
