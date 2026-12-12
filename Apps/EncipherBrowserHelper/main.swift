import AppKit
import Foundation

private let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)
    .flatMap { $0.isEmpty || $0.contains("$(") ? nil : $0 }

private func connect(to path: String) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if connected == 0 { return fd }
    close(fd)
    return nil
}

private func pump(from input: Int32, to output: Int32) -> Never {
    var buffer = [UInt8](repeating: 0, count: 65_536)
    while true {
        let count = read(input, &buffer, buffer.count)
        if count <= 0 { exit(0) }
        var offset = 0
        while offset < count {
            let written = buffer[offset..<count].withUnsafeBytes { write(output, $0.baseAddress, $0.count) }
            if written <= 0 { exit(0) }
            offset += written
        }
    }
}

private func failAppUnavailable() -> Never {
    let json = Data(#"{"v":1,"type":"appUnavailable"}"#.utf8)
    var length = UInt32(json.count).littleEndian
    FileHandle.standardOutput.write(Data(bytes: &length, count: 4) + json)
    exit(1)
}

signal(SIGPIPE, SIG_IGN)
guard let socketPath = BridgeSocket.url(appIdentifierPrefix: prefix)?.path else { failAppUnavailable() }

var connection = connect(to: socketPath)
if connection == nil, let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
    // Contents/Helpers/EncipherBrowserHelper → Encipher.app
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.hides = true
    NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    for _ in 0..<40 where connection == nil {
        usleep(250_000)
        connection = connect(to: socketPath)
    }
}
guard let fd = connection else { failAppUnavailable() }

Thread.detachNewThread { pump(from: STDIN_FILENO, to: fd) }
pump(from: fd, to: STDOUT_FILENO)
