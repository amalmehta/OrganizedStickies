import AppKit
import ImageIO
import Observation
import StickiesCore
import UniformTypeIdentifiers

/// Pictures for cards and the editor, loaded once in the background and
/// shrunk to what a card can show, so scrolling never decodes a full-size
/// screenshot. Each picture keeps its natural size in points (a Retina
/// screenshot 2880 pixels wide is 1440 points), so a small picture isn't
/// blown up past its real size.
@MainActor @Observable
final class NoteImageCache {
    static let shared = NoteImageCache()

    private(set) var images: [String: NSImage] = [:]
    /// Linked from a note, but the file isn't in `.images`.
    private(set) var missing: Set<String> = []
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored var root: URL?

    /// Big enough for the widest card on a Retina screen at the largest text size.
    nonisolated static let maxPixels = 1200

    func url(_ name: String) -> URL? {
        root?.appendingPathComponent(NoteImages.folderName, isDirectory: true).appendingPathComponent(name)
    }

    /// The picture if it's ready; otherwise starts loading it and returns nil.
    func image(_ name: String) -> NSImage? {
        if let i = images[name] { return i }
        load([name])
        return nil
    }

    /// Height ÷ width, once the picture is known.
    func aspect(_ name: String) -> Double? {
        guard let s = images[name]?.size, s.width > 0 else { return nil }
        return s.height / s.width
    }

    func put(_ name: String, _ image: NSImage) {
        images[name] = image
        missing.remove(name)
    }

    /// Right now, on this thread. For opening the editor, which needs every
    /// picture's size before it can lay out; usually already loaded.
    func imageNow(_ name: String) -> NSImage? {
        if let i = images[name] { return i }
        guard let url = url(name), let i = Self.thumbnail(url: url) else { return nil }
        put(name, i)
        return i
    }

    func load(_ names: [String]) {
        let todo = names.filter { images[$0] == nil && !loading.contains($0) && !missing.contains($0) }
        guard !todo.isEmpty else { return }
        loading.formUnion(todo)
        let urls = todo.compactMap { n in url(n).map { (n, $0) } }
        Task.detached(priority: .userInitiated) {
            var found: [(String, CGImage, CGSize)] = []
            var gone: [String] = []
            for (name, url) in urls {
                if let (cg, size) = Self.decode(CGImageSourceCreateWithURL(url as CFURL, nil)) { found.append((name, cg, size)) }
                else { gone.append(name) }
            }
            await MainActor.run {
                for (name, cg, size) in found { self.put(name, NSImage(cgImage: cg, size: size)) }
                self.missing.formUnion(gone)
                self.loading.subtract(todo)
            }
        }
    }

    /// After a reload: forget pictures that were missing, in case they're back.
    func retryMissing() { missing = [] }

    nonisolated static func thumbnail(url: URL) -> NSImage? {
        decode(CGImageSourceCreateWithURL(url as CFURL, nil)).map { NSImage(cgImage: $0.0, size: $0.1) }
    }

    nonisolated static func thumbnail(data: Data) -> NSImage? {
        decode(CGImageSourceCreateWithData(data as CFData, nil)).map { NSImage(cgImage: $0.0, size: $0.1) }
    }

    /// Every pixel, for Full Screen, where a card's shrunk copy would look
    /// soft. Not kept in the cache: one at a time is all a screen shows.
    nonisolated static func fullSize(url: URL) -> (CGImage, CGSize)? {
        decode(CGImageSourceCreateWithURL(url as CFURL, nil), full: true)
    }

    /// A shrunk copy (or every pixel) and the picture's natural size in points.
    nonisolated static func decode(_ source: CGImageSource?, full: Bool = false) -> (CGImage, CGSize)? {
        guard let source, CGImageSourceGetCount(source) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        var w = (props[kCGImagePropertyPixelWidth] as? Double) ?? 0
        var h = (props[kCGImagePropertyPixelHeight] as? Double) ?? 0
        if let o = props[kCGImagePropertyOrientation] as? Int, o >= 5 { swap(&w, &h) } // rotated 90°
        let dpi = (props[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? 72
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: full ? max(Int(max(w, h)), 1) : maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        if w == 0 || h == 0 { w = Double(cg.width); h = Double(cg.height) }
        let points = CGSize(width: w * 72 / dpi, height: h * 72 / dpi)
        return (cg, points)
    }
}

/// A picture someone pasted or dropped, before it's saved.
enum IncomingImage {
    /// A picture file (from Finder, or a browser drag). Copied as is.
    case file(URL)
    /// Bytes already in a format any Markdown app shows.
    case data(Data, ext: String)
    /// TIFF, which the Mac puts on the clipboard; saved as PNG.
    case tiff(Data)

    static let fileExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp"]

    /// What a pasteboard holds, in order: pictures first, unless it's text
    /// that happens to come with a picture of itself (Excel, Word).
    static func read(_ pb: NSPasteboard) -> (images: [IncomingImage], text: String?) {
        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { fileExtensions.contains($0.pathExtension.lowercased()) }
        if !files.isEmpty { return (files.map { .file($0) }, nil) }

        let text = pb.string(forType: .string)
        let isProse = text.map { t in
            let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
            // A lone link usually just names the picture that came with it.
            return !s.isEmpty && !(s.hasPrefix("http") && !s.contains(where: \.isWhitespace))
        } ?? false
        if !isProse {
            if let d = pb.data(forType: .png) { return ([.data(d, ext: "png")], nil) }
            if let d = pb.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) { return ([.data(d, ext: "jpg")], nil) }
            if let d = pb.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)) { return ([.data(d, ext: "heic")], nil) }
            if let d = pb.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)) { return ([.data(d, ext: "gif")], nil) }
            if let d = pb.data(forType: .tiff) { return ([.tiff(d)], nil) }
        }
        if let text { return ([], text) }
        // Rich text with no plain copy (rare): take its words.
        if let rtf = pb.data(forType: .rtf), let a = NSAttributedString(rtf: rtf, documentAttributes: nil) { return ([], a.string) }
        return ([], nil)
    }

    static func canRead(_ pb: NSPasteboard) -> Bool {
        let r = read(pb)
        return !r.images.isEmpty || r.text != nil
    }
}
