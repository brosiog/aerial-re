// Fullscreen saver: one AVQueuePlayer driving every screen's AVPlayerLayer.

import AppKit
import AVFoundation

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
        let videos = Settings.selectedURLs()
        guard !videos.isEmpty else {
            NSLog("AerialLite: no videos in \(Settings.cacheDir) — nothing to play")
            return
        }
        isActive = true

        playlist = videos.map { AVPlayerItem(url: $0) }
        let queue = AVQueuePlayer(items: playlist)
        queue.actionAtItemEnd = .advance
        queue.automaticallyWaitsToMinimizeStalling = false
        player = queue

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
            if NSScreen.screens.isEmpty { self?.finish() }
        }
    }

    func nextClip() {
        guard let queue = player, let cur = queue.currentItem else { return }
        queue.advanceToNextItem()
        _ = cur
    }

    private func refillIfNeeded() {
        guard isActive, let queue = player, queue.items().isEmpty else { return }
        let videos = Settings.selectedURLs()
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