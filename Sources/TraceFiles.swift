import Foundation

enum TraceFiles {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Logs/Glide.noindex", isDirectory: true)
    }

    static func deadline(_ name: String) -> Date? {
        let parts = name.components(separatedBy: ".")
        guard parts.count == 4, parts[0] == "session", parts[3] == "jsonl",
            let seconds = Int(parts[1]), seconds > 0, seconds < 10_000_000_000,
            UUID(uuidString: parts[2]) != nil
        else { return nil }
        return Date(timeIntervalSince1970: Double(seconds))
    }

    static func remove(_ file: URL) throws {
        guard deadline(file.lastPathComponent) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        guard unlink(file.path) == 0 || errno == ENOENT else { throw CocoaError(.fileWriteNoPermission) }
    }

    #if !TRACE_EXPIRY
        static func prepare(_ folder: URL) throws {
            let fs = FileManager.default
            try fs.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let info = try fs.attributesOfItem(atPath: folder.path)
            guard info[.type] as? FileAttributeType == .typeDirectory, info[.ownerAccountID] as? UInt32 == getuid(),
                info[.posixPermissions] as? Int == 0o700
            else { throw CocoaError(.fileWriteNoPermission) }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = folder
            try url.setResourceValues(values)
        }

        // The timer gets one filename, no inherited environment, audio, command text or key.
        static func scheduleRemoval(of file: URL) throws {
            let timer = Process()
            #if CHECKS
                timer.executableURL = URL(fileURLWithPath: ".build/GlideTraceExpiry").standardizedFileURL
            #else
                timer.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/GlideTraceExpiry")
            #endif
            timer.currentDirectoryURL = file.deletingLastPathComponent()
            timer.arguments = [file.lastPathComponent]
            timer.environment = [:]
            timer.standardInput = FileHandle.nullDevice
            timer.standardOutput = FileHandle.nullDevice
            timer.standardError = FileHandle.nullDevice
            try timer.run()
        }

        static func latest(in folder: URL, now: Date = Date(), restoreTimers: Bool = false) -> URL? {
            let fs = FileManager.default
            guard let info = try? fs.attributesOfItem(atPath: folder.path),
                info[.type] as? FileAttributeType == .typeDirectory,
                let files = try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            else { return nil }
            var newest: (URL, Date)?
            for file in files {
                guard let expiry = deadline(file.lastPathComponent) else { continue }
                if expiry <= now {
                    try? remove(file)
                } else if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    if restoreTimers { try? scheduleRemoval(of: file) }
                    if expiry > (newest?.1 ?? .distantPast) { newest = (file, expiry) }
                }
            }
            return newest?.0
        }
    #endif
}

#if TRACE_EXPIRY
    // A one-shot wall-clock timer survives quitting the panel and exits on early deletion.
    @main
    struct GlideTraceExpiry {
        static func main() {
            guard CommandLine.arguments.count == 2 else { exit(1) }
            let name = CommandLine.arguments[1]
            guard let deadline = TraceFiles.deadline(name), !name.contains("/") else { exit(1) }
            let fd = open(name, O_EVTONLY | O_NOFOLLOW)
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { exit(0) }
            let watch = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.delete], queue: .main)
            watch.setEventHandler { exit(0) }
            watch.resume()
            let when = timespec(tv_sec: Int(deadline.timeIntervalSince1970), tv_nsec: 0)
            DispatchQueue.main.asyncAfter(wallDeadline: DispatchWallTime(timespec: when)) {
                withExtendedLifetime(watch) {
                    var original = stat()
                    var current = stat()
                    if fstat(fd, &original) == 0, lstat(name, &current) == 0, original.st_ino == current.st_ino,
                        original.st_dev == current.st_dev
                    {
                        try? TraceFiles.remove(URL(fileURLWithPath: name))
                    }
                    exit(0)
                }
            }
            dispatchMain()
        }
    }
#endif
