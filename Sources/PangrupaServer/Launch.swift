import Foundation
import PangrupaCore
import PangrupaCLIKit
#if os(Linux)
import Glibc
#elseif os(Windows)
import WinSDK
#else
import Darwin
#endif

public enum LocalServer {
    private static let help = """
    \(PangrupaProduct.cliName) serve [--port PORT] [--data-dir DIRECTORY] [--assets Web/dist/local]
                         [--no-open --launch-file NEW_FILE] [--import LEGACY_COPY]
    Import reads a copy containing owner.txt and journal.jsonl; each run adds new projects.
    If PORT is busy, the launch URL uses a different loopback port.
    With no arguments, start the loopback server and open the browser.
    For CLI commands use \(PangrupaProduct.cliName) --help.
    """

    public static func run(_ arguments: [String]) async -> Int32 {
        #if !os(Windows)
        // A worker can exit before consuming its input. Report the error, not SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        #endif
        var port = Int.random(in: 49152...65535)
        let paths = LocalCLI().paths
        var directory = paths.dataDir
        var root: URL?, launchFile: String?, legacy: URL?
        var isolated = paths.configDir == directory
        var openBrowser = true
        var args = arguments.makeIterator()
        while let flag = args.next() {
            if flag == "--help" { print(help); return 0 }
            if flag == "--no-open" { openBrowser = false; continue }
            guard let value = args.next(), !value.isEmpty else { return fail(help, 2) }
            switch flag {
            case "--port":
                guard let n = Int(value), (1024...65535).contains(n) else { return fail(help, 2) }
                port = n
            case "--data-dir": directory = URL(fileURLWithPath: value); isolated = true
            case "--import": legacy = URL(fileURLWithPath: value)
            case "--assets": root = URL(fileURLWithPath: value)
            case "--launch-file": launchFile = value
            default: return fail(help, 2)
            }
        }
        guard openBrowser || launchFile != nil else { return fail(help, 2) }
        do {
            let files = try root.map(loadAssets) ?? embeddedAssets
            guard files["index.html"] != nil else {
                return fail("No local web build. Run Packaging/build-local.sh or specify --assets.")
            }
            let vault: Vault
            do { vault = try Vault(directory) }
            catch let error as Failure where error.code == "locked" && arguments.isEmpty {
                guard await Reopen.request(directory) else { throw error }
                return 0
            }
            #if os(Windows)
            try checkWindowsTempPath()
            #endif
            let projects = Projects(vault)
            let providers = try Providers(vault, store: isolated ? nil : SettingsStore())
            if let legacy { try await projects.importLegacy(legacy) }
            let launch = launchFile
            let shouldOpen = openBrowser
            defer { ProcessACPTransport.shutdownAll() }
            // Never issue a code until our own listener has bound successfully.
            for attempt in 0..<5 {
                let code = Session.token()
                let session = Session(port: port, code: code)
                let api = API(session: session, projects: projects, providers: providers, assets: files)
                let url = session.origin + "/#code=" + code
                let tray = Tray(open: {
                    Task { if let fresh = await session.issue() { openBrowserURL(fresh) } }
                }, quit: { Task { await api.quit() } })
                defer { tray.stop() }
                do {
                    try await api.serve(port: port) {
                        if let launch {
                            do { try writeLaunchFile(launch, url: url) }
                            catch { exit(fail("Choose a new private launch file.")) }
                        }
                        if shouldOpen {
                            tray.start(directory: vault.directory)
                            openBrowserURL(url)
                        }
                    }
                    ProcessACPTransport.shutdownAll()
                    await projects.shutdown()
                    return 0
                } catch {
                    guard attempt < 4, !(await session.didBind) else { throw error }
                    port = Int.random(in: 49152...65535)
                }
            }
            return fail("Could not bind the local server.")
        } catch let failure as Failure { return fail(failure.message) }
        catch { return fail("Cannot start local server. Check the port and data and assets directories.") }
    }

    #if os(Windows)
    private static func checkWindowsTempPath() throws {
        // Match SwiftNIO's resolved path, including the trailing backslash. A path
        // that doesn't fit this UTF-16 buffer can't fit the smaller UTF-8 socket path.
        var buffer = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
        let count = buffer.withUnsafeMutableBufferPointer { GetTempPath2W(DWORD($0.count), $0.baseAddress) }
        guard count > 0, Int(count) < buffer.count else { throw tempPathFailure }
        try validateWindowsTempPath(String(decoding: buffer.prefix(Int(count)), as: UTF16.self),
                                    processID: GetCurrentProcessId(), ticks: GetTickCount64())
    }
    #endif

    private static let tempPathFailure = Failure("temp_path", "Cannot use the Windows temporary path for local sockets. Set TMP to a shorter, private writable directory and restart.")

    static func validateWindowsTempPath(_ path: String, processID: UInt32, ticks: UInt64) throws {
        // SelectorWSAPoll traps if sockaddr_un.sun_path exceeds 108 bytes including NUL.
        // Worker thread IDs aren't assigned yet; allow a full DWORD and one more
        // tick digit in case uptime crosses a decimal boundary during startup.
        let suffix = "nio-wakeup-\(processID)-\(UInt32.max)-\(ticks).sock"
        let rollover = String(ticks).count < String(UInt64.max).count ? 1 : 0
        guard path.utf8.count + suffix.utf8CString.count + rollover <= 108 else { throw tempPathFailure }
    }

    static func writeLaunchFile(_ path: String, url: String) throws {
        let data = Data((url + "\n").utf8)
        #if os(Windows)
        try WindowsStorage.createExclusive(URL(fileURLWithPath: path), data: data)
        #else
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure.storage }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        #endif
    }

    private static func openBrowserURL(_ url: String) {
        let browser = Process()
        #if os(macOS)
        browser.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        #elseif os(Windows)
        // Dispatch the generated loopback URL to the registered HTTP handler in
        // a child with a filtered environment, not through Explorer or cmd.exe.
        var path = [WCHAR](repeating: 0, count: 32768)
        let capacity = UINT(path.count)
        let length = GetSystemDirectoryW(&path, capacity)
        guard length > 0, length < capacity else {
            _ = fail("Could not locate the system directory. Use --no-open --launch-file NEW_FILE.")
            return
        }
        let system = URL(fileURLWithPath: String(decoding: path.prefix(Int(length)), as: UTF16.self))
        browser.executableURL = system.appendingPathComponent("rundll32.exe")
        browser.arguments = [system.appendingPathComponent("url.dll").path + ",FileProtocolHandler", url]
        #else
        browser.executableURL = URL(fileURLWithPath: "/usr/bin/xdg-open")
        #endif
        #if !os(Windows)
        browser.arguments = [url]
        #endif
        browser.environment = ProcessInfo.processInfo.environment.filter { $0.key.uppercased() != "PANGRUPA_API_KEY" }
        browser.standardOutput = FileHandle.nullDevice
        browser.standardError = FileHandle.nullDevice
        do { try browser.run() }
        catch { _ = fail("Could not open the browser. Use --no-open --launch-file NEW_FILE.") }
    }
    private static func fail(_ message: String, _ status: Int32 = 1) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return status
    }

    private static func loadAssets(_ root: URL) throws -> [String: Data] {
        let base = root.resolvingSymlinksInPath()
        var files: [String: Data] = [:]
        for relative in try FileManager.default.subpathsOfDirectory(atPath: base.path) {
            #if os(Windows)
            let name = relative.replacingOccurrences(of: "\\", with: "/")
            #else
            let name = relative
            #endif
            let file = base.appendingPathComponent(name)
            guard !name.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                  file.resolvingSymlinksInPath().pathComponents.starts(with: base.pathComponents),
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            files[name] = try Data(contentsOf: file)
        }
        return files
    }
}
