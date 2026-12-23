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
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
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
        table.rowHeight = 80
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
        check.font = .systemFont(ofSize: 13)
        check.lineBreakMode = .byTruncatingMiddle
        check.translatesAutoresizingMaskIntoConstraints = false

        let sizeLabel = NSTextField(labelWithString: prettySize(url))
        sizeLabel.font = .systemFont(ofSize: 11)
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false

        let texts = NSStackView(views: [check, sizeLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        texts.translatesAutoresizingMaskIntoConstraints = false

        let thumb = NSImageView()
        thumb.wantsLayer = true
        thumb.layer?.contentsGravity = .resizeAspectFill   // consistent 16:9 crop
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.layer?.borderWidth = 1
        thumb.layer?.borderColor = NSColor.separatorColor.cgColor
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.image = Thumbnailer.shared.imageOrSchedule(for: url) ?? Thumbnailer.placeholder

        let container = NSView()
        container.addSubview(texts)
        container.addSubview(thumb)
        NSLayoutConstraint.activate([
            thumb.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            thumb.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 128),
            thumb.heightAnchor.constraint(equalToConstant: 72),
            texts.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            texts.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            texts.trailingAnchor.constraint(equalTo: thumb.leadingAnchor, constant: -10),
        ])
        return container
    }

    private func prettySize(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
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