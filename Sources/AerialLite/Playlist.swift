// Playlist browser: pick which cached clips play. Selection persists in
// defaults and is honored by Saver on start and on refill.

import AppKit

final class PlaylistWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let window: NSWindow
    private let table = NSTableView()
    private let search = NSSearchField()
    private var allNames: [String] = []
    private var visible: [String] = []
    private var selected = Set(Settings.selection)
    private let onPlay: () -> Void

    init(onPlay: @escaping () -> Void) {
        self.onPlay = onPlay
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
        )
        window.title = "AerialLite Playlist"
        window.isReleasedWhenClosed = false
        super.init()

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("clip"))
        column.width = 520
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 48
        Thumbnailer.shared.onReady = { [weak self] _ in self?.table.reloadData() }
        table.usesAlternatingRowBackgroundColors = true

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.translatesAutoresizingMaskIntoConstraints = false

        search.placeholderString = "Filter clips…"
        search.target = self
        search.action = #selector(filter(_:))
        search.translatesAutoresizingMaskIntoConstraints = false

        let play = NSButton(title: "Play Selection", target: self, action: #selector(playSelected))
        play.keyEquivalent = "\r"
        let all = NSButton(title: "Select All", target: self, action: #selector(selectAll))
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearSel))
        let count = NSTextField(labelWithString: "")
        count.font = .systemFont(ofSize: 11)
        count.textColor = .secondaryLabelColor

        let buttons = NSStackView(views: [play, all, clear, count])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        let root = NSStackView()
        root.orientation = .vertical
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        root.addArrangedSubview(search)
        root.addArrangedSubview(scroll)
        root.addArrangedSubview(buttons)
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView?.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            root.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            root.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
        ])

        reloadNames()
        updateCount(count)
        self.countLabel = count
    }

    private var countLabel: NSTextField?

    func show() {
        reloadNames()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func reloadNames() {
        let fm = FileManager.default
        let dir = Settings.cacheDir
        allNames = ((try? fm.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { ["mov", "m4v", "mp4"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        selected = selected.intersection(allNames)
        applyFilter()
    }

    @objc private func filter(_ sender: NSSearchField) { applyFilter() }

    private func applyFilter() {
        let q = search.stringValue.lowercased()
        visible = q.isEmpty ? allNames : allNames.filter { $0.lowercased().contains(q) }
        table.reloadData()
    }

    private func updateCount(_ label: NSTextField? = nil) {
        let l = label ?? countLabel
        l?.stringValue = "\(selected.count) of \(allNames.count) selected — none selected plays everything"
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let name = visible[row]
        let url = URL(fileURLWithPath: Settings.cacheDir).appendingPathComponent(name)

        let check = NSButton(checkboxWithTitle: name, target: self, action: #selector(toggle(_:)))
        check.state = selected.contains(name) ? .on : .off
        check.tag = row
        check.font = .systemFont(ofSize: 12)
        check.translatesAutoresizingMaskIntoConstraints = false

        let thumb = NSImageView()
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.backgroundColor = NSColor.black.cgColor
        thumb.layer?.cornerRadius = 4
        thumb.layer?.masksToBounds = true
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.image = Thumbnailer.shared.imageOrSchedule(for: url)

        let container = NSView()
        container.addSubview(check)
        container.addSubview(thumb)
        NSLayoutConstraint.activate([
            check.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            check.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            thumb.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            thumb.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 96),
            thumb.heightAnchor.constraint(equalToConstant: 54),
        ])
        return container
    }

    @objc private func toggle(_ sender: NSButton) {
        let name = visible[sender.tag]
        if sender.state == .on { selected.insert(name) } else { selected.remove(name) }
        Settings.saveSelection(selected.sorted())
        updateCount()
    }

    @objc private func selectAll() {
        selected = Set(allNames)
        Settings.saveSelection(selected.sorted())
        table.reloadData()
        updateCount()
    }

    @objc private func clearSel() {
        selected = []
        Settings.saveSelection(selected.sorted())
        table.reloadData()
        updateCount()
    }

    @objc private func playSelected() {
        Settings.saveSelection(selected.sorted())
        window.orderOut(nil)
        onPlay()
    }
}