// AerialLite — minimal-RAM reimplementation of the Aerial screensaver.
//
// Upstream Aerial (AerialScreensaver/Aerial 4.x) renders inside a remote
// CAContext where AVPlayerLayer is unusable, so it hand-pumps AVAssetReader
// sample buffers into AVSampleBufferDisplayLayers with ~2 s of look-ahead,
// a pre-buffered second reader and one decoder fanned out to N layers.
// At 4K/240 fps a decoded frame is tens of MB, so the backlog alone runs
// ~1 GB (the source even documents a 52,000-frame / 154 GiB field incident).
//
// This app plays the SAME cached files through AVPlayer + AVPlayerLayer in
// a normal window server context. AVPlayer keeps its own bounded decode
// buffers, so RSS stays a few hundred MB instead of ~1 GB.
//
// Modes:
//   AerialLite            idle-triggered agent (default): starts after
//                         IdleDelay seconds of no input, quits the saver on
//                         key press / mouse click, stays resident.
//   AerialLite --play     start immediately (testing / manual use).
//   AerialLite --help     usage.
//
// Settings (defaults write com.aerial.lite <key> <value>):
//   IdleDelay   seconds before the saver starts (default 300)
//   CacheDir    folder of .mov/.m4v/.mp4 clips
//               (default /Users/Shared/Aerial/Cache — Aerial's own cache)
//   Shuffle     1 = random order each run (default 1)
//   ExitDelay   seconds of grace before input can quit the saver (default 2)

import AppKit
import AVFoundation
import CoreGraphics
import Foundation

// MARK: - Settings

enum Settings {
    static let domain = "com.aerial.lite"
    static var idleDelay: Double { double("IdleDelay", default: 300) }
    static var cacheDir: String { string("CacheDir", default: "/Users/Shared/Aerial/Cache") }
    static var shuffle: Bool { int("Shuffle", default: 1) == 1 }
    static var exitDelay: Double { double("ExitDelay", default: 2) }

    static func string(_ key: String, default: String) -> String {
        UserDefaults(suiteName: domain)?.string(forKey: key) ?? `default`
    }
    static func double(_ key: String, default: Double) -> Double {
        let v = UserDefaults(suiteName: domain)?.object(forKey: key)
        if let d = v as? Double { return d }
        if let n = v as? NSNumber { return n.doubleValue }
        return `default`
    }
    static func int(_ key: String, default: Int) -> Int {
        let v = UserDefaults(suiteName: domain)?.object(forKey: key)
        if let n = v as? NSNumber { return n.intValue }
        return `default`
    }
}

// MARK: - Playlist

func collectVideos(in dir: String) -> [URL] {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
    let exts: Set<String> = ["mov", "m4v", "mp4"]
    let videos = items
        .map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
        .filter { exts.contains($0.pathExtension.lowercased()) }
    return Settings.shuffle ? videos.shuffled() : videos.sorted { $0.lastPathComponent < $1.lastPathComponent }
}

// MARK: - Saver

final class Saver: NSObject {
    private var windows: [NSWindow] = []
    private var player: AVQueuePlayer?
    private var playlist: [AVPlayerItem] = []
    private var startedAt = Date()
    private var monitors: [Any] = []
    private var heartbeat: Timer?
    private(set) var isActive = false

    var onFinished: (() -> Void)?

    func start() {
        guard !isActive else { return }
        let videos = collectVideos(in: Settings.cacheDir)
        guard !videos.isEmpty else {
            NSLog("AerialLite: no videos in \(Settings.cacheDir) — nothing to play")
            return
        }
        isActive = true

        // One AVQueuePlayer backs every screen's AVPlayerLayer: a single
        // bounded decode pipeline no matter how many displays.
        playlist = videos.map { AVPlayerItem(url: $0) }
        let queue = AVQueuePlayer(items: playlist)
        queue.actionAtItemEnd = .advance
        queue.automaticallyWaitsToMinimizeStalling = false
        player = queue

        // Loop forever: when the queue drains, refill it (reshuffled).
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, (note.object as? AVPlayerItem) === self.player?.currentItem else { return }
            DispatchQueue.main.async { self.refillIfNeeded() }
        }

        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame, styleMask: [.borderless],
                backing: .buffered, defer: false, screen: screen
            )
            window.level = .screenSaver
            window.backgroundColor = .black
            window.setFrame(screen.frame, display: true)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary]
            let contentView = window.contentView
            contentView?.wantsLayer = true
            let layer = AVPlayerLayer(player: queue)
            layer.videoGravity = .resizeAspectFill
            layer.frame = contentView?.bounds ?? .zero
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            contentView?.layer?.addSublayer(layer)
            windows.append(window)
            window.orderFrontRegardless()
        }
        queue.play()
        startedAt = Date()
        NSLog("AerialLite: playing \(videos.count) videos on \(windows.count) screen(s)")

        // Quit on user input, but only after a grace period so whatever woke
        // the machine doesn't insta-quit the saver.
        let local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            self?.handleInput()
            return event
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.handleInput()
        }
        if let local { monitors.append(local) }
        if let global { monitors.append(global) }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            if NSScreen.screens.isEmpty { self?.finish() } // displays went away
        }
    }

    private func refillIfNeeded() {
        guard isActive, let queue = player, queue.items().isEmpty else { return }
        let videos = collectVideos(in: Settings.cacheDir)
        playlist = videos.map { AVPlayerItem(url: $0) }
        queue.removeAllItems()
        for item in playlist {
            queue.insert(item, after: queue.items().last)
        }
        NSLog("AerialLite: playlist refilled (\(playlist.count) videos)")
    }

    private func handleInput() {
        guard Date().timeIntervalSince(startedAt) >= Settings.exitDelay else { return }
        finish()
    }

    func finish() {
        guard isActive else { return }
        isActive = false
        player?.pause()
        player = nil
        playlist = []
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        heartbeat?.invalidate()
        heartbeat = nil
        NSLog("AerialLite: saver stopped")
        onFinished?()
    }
}

// MARK: - HID idle time

func secondsSinceInput() -> Double {
    let key = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
    let mouse = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
    if key < 0 { return mouse }
    if mouse < 0 { return key }
    return min(key, mouse)
}

// MARK: - Agent

final class AppDelegate: NSObject, NSApplicationDelegate {
    let saver = Saver()
    var playNow = false
    var idleTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if playNow {
            saver.start()
            return
        }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, !self.saver.isActive else { return }
            let idle = secondsSinceInput()
            if idle >= Settings.idleDelay {
                NSLog("AerialLite: idle \(Int(idle))s ≥ \(Int(Settings.idleDelay))s — starting saver")
                self.saver.start()
            }
        }
    }
}

// MARK: - main

let args = CommandLine.arguments
if args.contains("--help") {
    print("""
    AerialLite — minimal-RAM Aerial screensaver
      (no args)   idle-triggered agent: starts after IdleDelay s, quits on input
      --play      start immediately
      --help      this text
    Settings: defaults write com.aerial.lite IdleDelay|CacheDir|Shuffle|ExitDelay <value>
    """)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
delegate.playNow = args.contains("--play")
app.delegate = delegate
app.run()