import AppKit
import Darwin

// Build separately. A bad model download, failed compiler or declined
// signature must never damage the user's working copy.
struct PackagingError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

let files = FileManager.default
guard CommandLine.arguments.count == 3 else {
    FileHandle.standardError.write(Data("Expected APP and SIGN_IDENTITY.\n".utf8))
    exit(1)
}
let destination = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let identifier = "local.flowclone.FlowLocal"

func run(_ tool: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 { throw PackagingError("\(tool) failed.") }
}

func checkDestination() throws -> Bool {
    guard destination.pathExtension == "app" else { throw PackagingError("APP must end in .app.") }
    guard files.fileExists(atPath: destination.path) else { return false }
    guard (try? files.destinationOfSymbolicLink(atPath: destination.path)) == nil,
          Bundle(url: destination)?.bundleIdentifier == identifier else {
        throw PackagingError("Refusing to replace an unrelated item at \(destination.path).")
    }
    let path = destination.resolvingSymlinksInPath().path
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    if running.contains(where: { $0.bundleURL?.resolvingSymlinksInPath().path == path && !$0.isTerminated }) {
        throw PackagingError("Quit Flow Local before replacing it, or use APP to build a separate copy.")
    }
    if files.fileExists(atPath: destination.appendingPathComponent("Contents/Resources/Parakeet").path),
       !files.fileExists(atPath: ".build/Models/Parakeet") {
        throw PackagingError("Run make parakeet to restore the model or choose a new APP path for Apple speech only.")
    }
    if files.fileExists(atPath: destination.appendingPathComponent("Contents/Resources/MyVoice").path),
       !files.fileExists(atPath: ".build/Models/MyVoice") {
        throw PackagingError("Run make voice to restore My Voice before replacing this bundle.")
    }
    return true
}

func assemble() throws {
    let replacing = try checkDestination()
    let workspace = URL(fileURLWithPath: ".build/Packages").appendingPathComponent(UUID().uuidString)
    let staged = workspace.appendingPathComponent("Flow Local.app")
    let contents = staged.appendingPathComponent("Contents")
    let macOS = contents.appendingPathComponent("MacOS")
    let resources = contents.appendingPathComponent("Resources")
    try files.createDirectory(at: workspace, withIntermediateDirectories: true)
    var preserveBackup = false
    defer { if !preserveBackup { try? files.removeItem(at: workspace) } }
    for directory in [macOS, resources, destination.deletingLastPathComponent()] {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    try run("/usr/bin/install", ["-m", "755", ".build/release/FlowLocal", macOS.appendingPathComponent("FlowLocal").path])
    try files.copyItem(atPath: "Packaging/Info.plist", toPath: contents.appendingPathComponent("Info.plist").path)
    try files.copyItem(atPath: "build/AppIcon.icns", toPath: resources.appendingPathComponent("AppIcon.icns").path)
    try run("/bin/sh", ["Packaging/Parakeet.sh", "embed", resources.appendingPathComponent("Parakeet").path])
    try run("/bin/sh", ["Packaging/Voice.sh", "embed", resources.appendingPathComponent("MyVoice").path])
    try run("/usr/bin/codesign", ["--force", "--options", "runtime", "--sign", CommandLine.arguments[2],
                                 "--entitlements", "Packaging/FlowLocal.entitlements", staged.path])
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])

    // The app may have launched while signing. If the destination was
    // created or removed by someone else, leave it alone.
    guard try checkDestination() == replacing else { throw PackagingError("APP changed while packaging.") }
    let flags = UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(staged.path, destination.path, flags) == 0 else {
        throw PackagingError("Could not install the signed app. \(String(cString: strerror(errno)))")
    }
    preserveBackup = replacing
    if replacing { print("Previous bundle saved at \(staged.path)") }
    print("Ready at \(destination.path)")
}

do {
    try assemble()
} catch {
    FileHandle.standardError.write(Data("Packaging failed. \(error)\n".utf8))
    exit(1)
}
