// Shared settings, playlist discovery and HID idle helpers.

import AppKit
import Foundation

enum Settings {
    static let domain = "com.aerial.lite"
    static var idleDelay: Double { double("IdleDelay", default: 300) }
    static var cacheDir: String { string("CacheDir", default: "/Users/Shared/Aerial/Cache") }
    static var shuffle: Bool { int("Shuffle", default: 1) == 1 }
    static var exitDelay: Double { double("ExitDelay", default: 2) }
    static var speed: Double { double("Speed", default: 1) }
    /// WindowServer level for wallpaper-mode windows (probe/adjust live).
    static var wallpaperLevel: Int { int("WallpaperLevel", default: -20) }
    static var wallpaperMode: Bool {
        get { defaults.bool(forKey: "WallpaperMode") }
        set { defaults.set(newValue, forKey: "WallpaperMode") }
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: domain) ?? .standard }

    static func string(_ key: String, default: String) -> String {
        defaults.string(forKey: key) ?? `default`
    }
    static func double(_ key: String, default: Double) -> Double {
        let v = defaults.object(forKey: key)
        if let d = v as? Double { return d }
        if let n = v as? NSNumber { return n.doubleValue }
        return `default`
    }
    static func int(_ key: String, default: Int) -> Int {
        let v = defaults.object(forKey: key)
        if let n = v as? NSNumber { return n.intValue }
        return `default`
    }
}

func collectVideos(in dir: String) -> [URL] {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
    let exts: Set<String> = ["mov", "m4v", "mp4"]
    let videos = items
        .map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
        .filter { exts.contains($0.pathExtension.lowercased()) }
    return Settings.shuffle ? videos.shuffled() : videos.sorted { $0.lastPathComponent < $1.lastPathComponent }
}

extension Settings {
    /// Filenames the user picked in the playlist browser; empty = play all.
    static var selection: [String] { defaults.stringArray(forKey: "SelectedVideos") ?? [] }
    static func saveSelection(_ names: [String]) { defaults.set(names, forKey: "SelectedVideos") }

    /// Clips to play: the persisted selection (existing files, in order),
    /// or the whole cache folder when nothing is selected.
    static func selectedURLs() -> [URL] {
        let fm = FileManager.default
        let sel = selection
        guard !sel.isEmpty else { return collectVideos(in: cacheDir) }
        let urls = sel.map { URL(fileURLWithPath: cacheDir).appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return collectVideos(in: cacheDir) }
        return shuffle ? urls.shuffled() : urls
    }
}

func secondsSinceInput() -> Double {
    let key = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
    let mouse = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
    if key < 0 { return mouse }
    if mouse < 0 { return key }
    return min(key, mouse)
}