// Menu-bar app shell: status item, transport menu, settings window,
// start-at-login, idle trigger.

import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    let saver = Saver()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var playlistWC: PlaylistWindowController?
    private var idleTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        saver.onFinished = { [weak self] in self?.refreshMenu() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "wind", accessibilityDescription: "AerialLite")
        refreshMenu()

        if CommandLine.arguments.contains("--settings") {
            showSettings()
        }
        if CommandLine.arguments.contains("--playlist") {
            showPlaylist()
        }
        if CommandLine.arguments.contains("--play") {
            saver.start()
        } else if Settings.wallpaperMode {
            saver.start(mode: .wallpaper)
            // wallpaper mode is always-on; no idle trigger needed
        } else {
            idleTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                guard let self, !self.saver.isActive else { return }
                if secondsSinceInput() >= Settings.idleDelay {
                    NSLog("AerialLite: idle \(Int(secondsSinceInput()))s — starting saver")
                    self.saver.start()
                    self.refreshMenu()
                }
            }
        }
    }

    // MARK: menu

    private func refreshMenu() {
        let menu = NSMenu()
        menu.addItem(makeItem("Play Now", #selector(playNow)))
        let stop = makeItem("Stop", #selector(stopSaver))
        stop.isEnabled = saver.isActive
        menu.addItem(stop)
        let next = makeItem("Next Clip", #selector(nextClip))
        next.isEnabled = saver.isActive
        menu.addItem(next)
        menu.addItem(.separator())
        let wp = makeItem("Desktop Wallpaper", #selector(toggleWallpaper))
        wp.state = Settings.wallpaperMode ? .on : .off
        menu.addItem(wp)
        menu.addItem(.separator())
        menu.addItem(makeItem("Playlist…", #selector(showPlaylist)))
        menu.addItem(makeItem("Settings…", #selector(showSettings)))
        menu.addItem(makeItem("Open Cache Folder", #selector(openCache)))
        let login = makeItem("Start at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(makeItem("Quit AerialLite", #selector(quit)))
        statusItem.menu = menu
    }

    private func makeItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleWallpaper() {
        Settings.wallpaperMode.toggle()
        saver.finish()
        if Settings.wallpaperMode {
            saver.start(mode: .wallpaper)
        }
        refreshMenu()
    }

    @objc private func playNow() { saver.start(); refreshMenu() }
    @objc private func stopSaver() { saver.finish() }
    @objc private func nextClip() { saver.nextClip() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openCache() {
        let url = URL(fileURLWithPath: Settings.cacheDir)
        if NSWorkspace.shared.open(url) == false {
            NSSound.beep()
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.beginSheetModal(for: settingsWindow ?? NSWindow()) { _ in }
        }
        refreshMenu()
    }

    @objc func showPlaylist() {
        if playlistWC == nil {
            playlistWC = PlaylistWindowController(onPlay: { [weak self] in
                guard let self else { return }
                self.saver.finish()   // restart so the new selection takes effect
                self.saver.start()
                self.refreshMenu()
            })
        }
        playlistWC?.show()
    }

    // MARK: settings window

    @objc func showSettings() {
        if let w = settingsWindow {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 240),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "AerialLite Settings"
        window.isReleasedWhenClosed = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Idle delay
        let idleField = NSTextField(string: String(Int(Settings.idleDelay)))
        idleField.alignment = .right
        idleField.target = self
        idleField.action = #selector(saveIdle(_:))
        stack.addArrangedSubview(row("Start saver after (s of idle):", idleField))

        // Shuffle
        let shuffle = NSButton(checkboxWithTitle: "Shuffle playlist", target: self, action: #selector(saveShuffle(_:)))
        shuffle.state = Settings.shuffle ? .on : .off
        stack.addArrangedSubview(shuffle)

        // Speed
        let speed = NSSlider(value: Settings.speed, minValue: 0.1, maxValue: 4,
                             target: self, action: #selector(saveSpeed(_:)))
        speed.widthAnchor.constraint(equalToConstant: 180).isActive = true
        stack.addArrangedSubview(row("Wallpaper speed:", speed))

        // Cache folder
        let cacheLabel = NSTextField(labelWithString: Settings.cacheDir)
        cacheLabel.font = .systemFont(ofSize: 11)
        cacheLabel.textColor = .secondaryLabelColor
        cacheLabel.lineBreakMode = .byTruncatingMiddle
        let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseCache(_:)))
        let cacheRow = NSStackView(views: [cacheLabel, choose])
        stack.addArrangedSubview(row("Cache folder:", cacheRow))

        let note = NSTextField(wrappingLabelWithString:
            "Changes apply on the next playback. Quitting this app stops the idle trigger.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)

        window.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            stack.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
        ])
        window.setContentSize(stack.fittingSize)
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func row(_ label: String, _ view: NSView) -> NSStackView {
        let r = NSStackView(views: [NSTextField(labelWithString: label), view])
        r.spacing = 8
        return r
    }

    @objc private func saveIdle(_ sender: NSTextField) {
        if let v = Double(sender.stringValue) {
            Settings.defaults.set(v, forKey: "IdleDelay")
        }
    }
    @objc private func saveSpeed(_ sender: NSSlider) {
        Settings.defaults.set(sender.doubleValue, forKey: "Speed")
        saver.setSpeed(sender.doubleValue)
    }

    @objc private func saveShuffle(_ sender: NSButton) {
        Settings.defaults.set(sender.state == .on ? 1 : 0, forKey: "Shuffle")
    }
    @objc private func chooseCache(_ sender: NSButton) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: Settings.cacheDir)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Settings.defaults.set(url.path, forKey: "CacheDir")
            NSLog("AerialLite: cache dir -> \(url.path)")
            self?.settingsWindow?.close()
        }
    }
}