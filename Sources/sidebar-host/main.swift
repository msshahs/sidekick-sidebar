import Darwin
import Foundation

// Chrome starts this tiny helper for the Sidekick Sidebar Bridge extension (native messaging). It has no logic of
// its own: it passes messages between Chrome (stdin/stdout) and the Sidekick Sidebar app over a Unix socket that only
// this user can open.
//
// When the app isn't running (it quit, or is being updated) the helper doesn't exit: it keeps Chrome's connection
// open and waits for the app, checking for its socket every second (every 5 s after a minute). An open connection
// keeps the extension awake, so it reconnects the moment the app is back, without relying on Chrome's timers, which
// Chrome may hold back while it sits in the background. It tells the extension {"type":"app"} when the app is there
// (the extension then says hello) and {"type":"app-gone"} when it leaves. It exits when Chrome closes the connection.

let folder = ProcessInfo.processInfo.environment["SIDEBAR_DATA_DIR"].map { URL(filePath: $0) } // tests only
  ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/SidebarApp")
let path = folder.appending(path: "bridge.sock").path
if ProcessInfo.processInfo.environment["SIDEBAR_DATA_DIR"] != nil { // tests only: record which socket we used
  try? "host pid \(getpid()) -> \(path)\n".write(to: folder.appending(path: "host.log"), atomically: true, encoding: .utf8)
}
signal(SIGPIPE, SIG_IGN) // a closed socket must be noticed as an error, not kill the helper

/// The app's socket, or -1 while the app is away. Guarded by `lock`.
nonisolated(unsafe) var app: Int32 = -1
let lock = NSLock()
let stdoutLock = NSLock()

func connectToApp() -> Int32 {
  let fd = socket(AF_UNIX, SOCK_STREAM, 0)
  var addr = sockaddr_un()
  addr.sun_family = sa_family_t(AF_UNIX)
  let bytes = Array(path.utf8)
  guard fd >= 0, bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { if fd >= 0 { close(fd) }; return -1 }
  withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
  let ok = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
  }
  if ok != 0 { close(fd); return -1 }
  var on: Int32 = 1
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
  return fd
}

func writeAll(_ fd: Int32, _ data: UnsafeRawBufferPointer) -> Bool {
  var sent = 0
  while sent < data.count {
    let w = write(fd, data.baseAddress! + sent, data.count - sent)
    if w <= 0 { return false }
    sent += w
  }
  return true
}

/// One native-messaging frame (4-byte little-endian length, then JSON) to Chrome.
func tellChrome(_ json: String) {
  let body = Array(json.utf8)
  var frame = withUnsafeBytes(of: UInt32(body.count).littleEndian) { Array($0) }
  frame += body
  stdoutLock.withLock { if !frame.withUnsafeBytes({ writeAll(STDOUT_FILENO, $0) }) { exit(0) } } // Chrome is gone
}

func readExactly(_ fd: Int32, _ n: Int) -> [UInt8]? {
  var buf = [UInt8](repeating: 0, count: n), got = 0
  while got < n {
    let r = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, n - got) }
    if r <= 0 { return nil }
    got += r
  }
  return buf
}

// App → Chrome: while connected, copy the app's frames through; when the app leaves, say so and wait for it again.
Thread {
  var wait: useconds_t = 1_000_000, waited: useconds_t = 0
  while true {
    let fd = connectToApp()
    if fd < 0 {
      usleep(wait); waited += wait
      if waited >= 60_000_000 { wait = 5_000_000 } // after a minute, check less often
      if waited % 25_000_000 < wait { tellChrome(#"{"type":"waiting"}"#) } // keeps the extension's worker awake
      continue
    }
    lock.withLock { app = fd }
    wait = 1_000_000; waited = 0
    tellChrome(#"{"type":"app"}"#)
    var buf = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      let n = read(fd, &buf, buf.count)
      if n <= 0 { break }
      let ok = stdoutLock.withLock { buf.withUnsafeBytes { writeAll(STDOUT_FILENO, UnsafeRawBufferPointer(rebasing: $0[0..<n])) } }
      if !ok { exit(0) } // Chrome is gone
    }
    lock.withLock { app = -1 }
    close(fd)
    tellChrome(#"{"type":"app-gone"}"#)
  }
}.start()

// Chrome → app: whole frames only, so the app never sees half a message; dropped while the app is away (the
// extension says hello again when it hears {"type":"app"}). Chrome closing the connection ends the helper.
while let head = readExactly(STDIN_FILENO, 4) {
  let len = Int(head.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
  guard len <= 64 * 1024 * 1024, let body = readExactly(STDIN_FILENO, len) else { break }
  let fd = lock.withLock { app }
  if fd >= 0, !(head + body).withUnsafeBytes({ writeAll(fd, $0) }) {
    lock.withLock { if app == fd { shutdown(fd, SHUT_RDWR) } } // the reader notices and waits for the app again
  }
}
exit(0)
