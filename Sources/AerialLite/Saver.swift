// Fullscreen saver: one AVQueuePlayer driving every screen's AVPlayerLayer.

import AppKit
import AVFoundation

enum SaverMode {
    case saver      // fullscreen, quits on input
    case wallpaper  // desktop-level windows behind everything, always on
}

final class Saver: NSObject {
    private var windows: [NSWindow] = []
    private var player: AVQueuePlayer?
    private var startedAt = Date()
    private var monitors: [Any] = []
    private var heartbeat: Timer?
    private var endObserver: NSObjectProtocol?
    private var refillPool: [URL] = []
    private var refillCursor = 0
    private var mode: SaverMode = .saver
    private(set) var isActive = false

    var onFinished: (() -> Void)?

    func start(mode: SaverMode = .saver) {
        guard !isActive else { return }
        self.mode = mode
        let videos = Settings.selectedURLs()
        guard !videos.isEmpty else {
            NSLog("AerialLite: no videos in \(Settings.cacheDir) — nothing to play")
            return
        }
        isActive = true

        let initial = videos.map { url in
            let it = AVPlayerItem(url: url)
            // Bound AVPlayer's forward read-ahead: on local 4K files it
            // otherwise buffers compressed samples without limit and the
            // footprint grows for hours (Activity Monitor: 588 MB).
            // 10 s of compressed samples: absorbs decode jitter without
            // the unbounded growth that hit 588 MB (~20 MB of data).
            it.preferredForwardBufferDuration = 10
            return it
        }
        let queue = AVQueuePlayer(items: initial)
        queue.actionAtItemEnd = .advance
        queue.automaticallyWaitsToMinimizeStalling = false
        player = queue
        refillPool = videos
        refillCursor = 0

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] _ in
            // No currentItem-identity guard: with .advance the current item
            // has already moved on by the time this runs on main, so an
            // identity check here silently drops every end event.
            guard let self, self.isActive else { return }
            DispatchQueue.main.async { self.refillIfNeeded() }
        }

        for screen in NSScreen.screens {
            let window = NSWindow(
                contentRect: screen.frame, styleMask: [.borderless],
                backing: .buffered, defer: false, screen: screen
            )
            // Wallpaper mode sits above the desktop wallpaper but below
            // normal windows (probed CGWindowLevelForKey value -20).
            window.level = mode == .saver
                ? .screenSaver
                : NSWindow.Level(rawValue: Settings.wallpaperLevel)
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
        queue.rate = Float(Settings.speed)
        queue.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                // Skip the initial item assignment: dipping there would
                // leave the wallpaper layer at opacity 0 (invisible window).
                guard let self, Date().timeIntervalSince(self.startedAt) > 1 else { return }
                self.dipFade()
            }
        }
        startedAt = Date()
        NSLog("AerialLite: playing \(videos.count) videos on \(windows.count) screen(s) [\(mode)]")
        for w in windows {
            NSLog("AerialLite: win visible=\(w.isVisible) onScreen=\(w.isOnActiveSpace) screen=\(w.screen != nil) level=\(w.level.rawValue) opacity=\(w.contentView?.layer?.opacity ?? -1)")
        }

        if mode == .saver {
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
    }

    /// Dip-to-black between clips (wallpaper mode parity with Aerial's
    /// transitions): collapse layer opacity on advance, fade back in.
    private func dipFade() {
        guard mode == .wallpaper else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0)
        for w in windows { w.contentView?.layer?.opacity = 0 }
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.6)
        CATransaction.setCompletionBlock { [weak self] in
            for w in self?.windows ?? [] { w.contentView?.layer?.opacity = 1 }
        }
        for w in windows { w.contentView?.layer?.opacity = 1 }
        CATransaction.commit()
    }

    func setSpeed(_ speed: Double) {
        player?.rate = Float(speed)
    }

    func nextClip() {
        guard let queue = player, let cur = queue.currentItem else { return }
        queue.advanceToNextItem()
        _ = cur
    }

    /// Per-clip-end maintenance, bounded in both directions: drop items
    /// that played to end (finished items pin compressed-sample buffers)
    /// and append one fresh item, so the queue size stays constant, the
    /// advance stays gapless and playback never stops at the end of the
    /// first pass (the old count<=2 guard never fired: played items were
    /// never removed, so the count never dropped).
    private func refillIfNeeded() {
        guard isActive, let queue = player else { return }
        let cur = queue.currentItem
        for item in queue.items() where item !== cur {
            let d = item.duration
            if d.isValid && !d.isIndefinite, item.currentTime().seconds >= d.seconds - 0.25 {
                queue.remove(item)
            }
        }
        guard !refillPool.isEmpty else { return }
        let url = refillPool[refillCursor % refillPool.count]
        refillCursor += 1
        let it = AVPlayerItem(url: url)
        it.preferredForwardBufferDuration = 10
        queue.insert(it, after: queue.items().last)
        NSLog("AerialLite: loop topped up (+1 item, queue \(queue.items().count) items)")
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
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        refillPool = []
        heartbeat?.invalidate()
        heartbeat = nil
        NSLog("AerialLite: saver stopped")
        onFinished?()
    }
}