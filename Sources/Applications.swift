import AppKit

// Only local application URLs can enter the index. Speech is never a path or URL.
struct Applications {
    @MainActor private static var sessionIndex: Self?
    @MainActor static func beginSession() { sessionIndex = installed() }
    @MainActor static func endSession() { sessionIndex = nil }
    private var names: [String: Set<URL>] = [:]

    private static func key(_ name: String) -> String {
        Intent.words(name).replacingOccurrences(of: " ", with: "")
    }

    mutating func add(_ url: URL, title: String? = nil) {
        guard url.isFileURL, url.pathExtension == "app" else { return }
        let full = Intent.words(title ?? url.deletingPathExtension().lastPathComponent)
        guard !full.isEmpty else { return }
        names[Self.key(full), default: []].insert(url)
        // A short name is usable only if it identifies exactly one bundle.
        let words = full.split(separator: " ")
        if words.count > 1, let last = words.last, last.count > 2 {
            names[Self.key(String(last)), default: []].insert(url)
        }
    }

    @MainActor static func installed() -> Self {
        let workspace = NSWorkspace.shared
        let files = FileManager.default
        var apps = Self()
        let roots = [
            "/Applications", "/System/Applications",
            files.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
        ]
        for root in roots {
            for path in [root, root + "/Utilities"] {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                for url
                    in (try? files.contentsOfDirectory(
                        at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
                {
                    apps.add(url.standardizedFileURL)
                }
            }
        }
        for app in workspace.runningApplications where app.activationPolicy == .regular {
            if let url = app.bundleURL { apps.add(url.standardizedFileURL, title: app.localizedName) }
        }
        return apps
    }

    func resolve(_ name: String) throws -> URL? {
        let key = Self.key(name)
        guard let matches = names[key] else {
            // A close spelling can suggest a retry, never authorize a launch.
            if (6...24).contains(key.count), key.allSatisfy(\.isLetter) {
                let limit = key.count >= 9 ? 4 : 2
                var nearby = Set<URL>()
                for (candidate, urls) in names where abs(candidate.count - key.count) <= 2 {
                    if key.difference(from: candidate).count <= limit { nearby.formUnion(urls) }
                }
                if nearby.count == 1, let url = nearby.first {
                    throw GlideError(
                        "Did you mean “Open \(url.deletingPathExtension().lastPathComponent)”? Please repeat the app name.",
                        diagnostic: "No exact app match. Suggested a similar name."
                    )
                }
            }
            return nil
        }
        guard matches.count == 1 else {
            throw GlideError("Several apps match. Use the full app name or open it yourself.")
        }
        return matches.first
    }

    @MainActor static func checkedID(for url: URL) throws -> String {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
            id != Bundle.main.bundleIdentifier, !Focus.protected(id),
            bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true,
            bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.resolvingSymlinksInPath().path
                == url.resolvingSymlinksInPath().path
        else { throw GlideError("Open this app manually. Glide needs one registered foreground app.") }
        return id
    }

    @MainActor static func foreground(_ app: NSRunningApplication) async throws {
        for _ in 0..<30 {
            try Task.checkCancellation()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return }
            try await Task.sleep(for: .milliseconds(60))
        }
        throw GlideError("The app did not come to the front. Check the window before continuing.")
    }

    @MainActor static func browser(for url: URL) -> URL? {
        let ws = NSWorkspace.shared
        guard let front = ws.frontmostApplication?.bundleURL else { return nil }
        return ws.urlsForApplications(toOpen: url).first {
            $0.standardizedFileURL.path == front.standardizedFileURL.path
        }
    }

    @MainActor static func perform(_ intent: Intent) async throws -> String {
        try Task.checkCancellation()
        let ws = NSWorkspace.shared
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        switch intent {
        case .activate(let name):
            guard let url = try (sessionIndex ?? installed()).resolve(name) else {
                throw GlideError("I couldn't identify that app. Try its full name.")
            }
            _ = try checkedID(for: url)
            let app = try await ws.openApplication(at: url, configuration: config)
            try await foreground(app)
            return "Opened \(app.localizedName ?? name)."
        case .website(let url):
            guard let browser = browser(for: url) ?? ws.urlForApplication(toOpen: url) else {
                throw GlideError("Choose a web browser on your Mac first.")
            }
            _ = try checkedID(for: browser)
            let app = try await ws.open([url], withApplicationAt: browser, configuration: config)
            try await foreground(app)
            return "Requested \(url.host ?? "the website") in \(app.localizedName ?? "the browser")."
        case .folder(let name):
            let files = FileManager.default
            let home = files.homeDirectoryForCurrentUser
            let folders = try files.contentsOfDirectory(
                at: home, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles
            )
            .filter { Intent.words($0.lastPathComponent) == Intent.words(name) }
            guard folders.count == 1, let folder = folders.first,
                let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]),
                info.isDirectory == true, info.isSymbolicLink == false, info.isPackage != true,
                ws.open(folder)
            else { throw GlideError("Choose a visible folder in Home.") }
            return "Opened \(folder.lastPathComponent)."
        default: throw GlideError("Unsupported launch request.")
        }
    }
}
