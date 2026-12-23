// On-demand clip thumbnails: AVAssetImageGenerator frame grabs cached under
// ~/Library/Caches/com.aerial.lite/Thumbs, generated with bounded
// concurrency so opening the playlist never blocks on decoders.

import AVFoundation
import AppKit
import Foundation

final class Thumbnailer {
    static let shared = Thumbnailer()
    /// Dark gradient shown until a real thumbnail is generated.
    static let placeholder: NSImage = {
        let img = NSImage(size: NSSize(width: 128, height: 72))
        img.lockFocus()
        NSGradient(colors: [NSColor(calibratedWhite: 0.16, alpha: 1),
                            NSColor(calibratedWhite: 0.07, alpha: 1)])!
            .draw(in: NSRect(x: 0, y: 0, width: 128, height: 72), angle: -90)
        img.unlockFocus()
        return img
    }()

    private let cacheDir: URL
    private var pending = Set<URL>()
    private var inflight = 0
    private let maxInflight = 3
    var onReady: ((URL) -> Void)?

    private init() {
        cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.aerial.lite/Thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    func cachedImage(for url: URL) -> NSImage? {
        NSImage(contentsOf: thumbPath(for: url))
    }

    /// Returns a cached thumbnail or schedules generation; callers show a
    /// placeholder until onReady fires.
    func imageOrSchedule(for url: URL) -> NSImage? {
        if let img = cachedImage(for: url) { return img }
        guard !pending.contains(url) else { return nil }
        pending.insert(url)
        drain()
        return nil
    }

    private func thumbPath(for url: URL) -> URL {
        let name = url.deletingPathExtension().lastPathComponent
        return cacheDir.appendingPathComponent("\(name).jpg")
    }

    private func drain() {
        while inflight < maxInflight, let url = pending.first {
            pending.remove(url)
            inflight += 1
            generate(url)
        }
    }

    private func generate(_ url: URL) {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 320, height: 180)
        let time = CMTime(seconds: 10, preferredTimescale: 600)
        gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self] _, image, _, result, _ in
            DispatchQueue.main.async {
                defer { self?.inflight -= 1; self?.drain() }
                guard result == .succeeded, let cg = image, let self else { return }
                let rep = NSBitmapImageRep(cgImage: cg)
                guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return }
                try? data.write(to: self.thumbPath(for: url))
                self.onReady?(url)
            }
        }
    }
}