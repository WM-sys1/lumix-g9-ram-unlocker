import SwiftUI
import UIKit
import Photos
import ImageIO

// MARK: - Model

struct LumixSDItem: Identifiable, Hashable {
    let id: String
    let title: String
    let dateString: String
    let isVideo: Bool
    let thumbURL: URL?
    let previewURL: URL?
    let originalJPEGURL: URL?
    let rawURL: URL?

    var hasRAW: Bool { rawURL != nil }
    var displayThumbURL: URL? { thumbURL ?? previewURL ?? originalJPEGURL }
    var displayPreviewURL: URL? { previewURL ?? originalJPEGURL ?? thumbURL }
}

enum SDDownloadQuality: String, CaseIterable, Identifiable {
    case fullJPEG = "Full JPEG"
    case fastPreview = "Fast (~150KB)"
    case raw = "RAW (.RW2)"
    var id: String { rawValue }
}

// MARK: - Fast UPnP / DIDL-Lite XML Parsers

private final class SOAPBrowseParser: NSObject, XMLParserDelegate {
    var resultXML: String = ""
    var totalMatches: Int = 0
    var numberReturned: Int = 0
    private var buffer = ""

    func parse(_ data: Data) {
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "Result" {
            resultXML = buffer
        } else if elementName == "TotalMatches", let v = Int(trimmed) {
            totalMatches = v
        } else if elementName == "NumberReturned", let v = Int(trimmed) {
            numberReturned = v
        }
        buffer = ""
    }
}

private final class DIDLLiteParser: NSObject, XMLParserDelegate {
    var items: [LumixSDItem] = []

    private var inItem = false
    private var itemID = ""
    private var title = ""
    private var dateStr = ""
    private var isVideo = false
    private var thumbURL: URL?
    private var previewURL: URL?
    private var originalJPEGURL: URL?
    private var rawURL: URL?

    private var currentProto = ""
    private var buffer = ""

    func parse(_ xmlString: String) -> [LumixSDItem] {
        guard let data = xmlString.data(using: .utf8) else { return [] }
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        buffer = ""
        if elementName == "item" {
            inItem = true
            itemID = attributeDict["id"] ?? UUID().uuidString
            title = ""
            dateStr = ""
            isVideo = false
            thumbURL = nil
            previewURL = nil
            originalJPEGURL = nil
            rawURL = nil
        } else if elementName == "res" && inItem {
            currentProto = (attributeDict["protocolInfo"] ?? "") + " " + (attributeDict["panasonic_com_pn"] ?? "")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inItem { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard inItem else { return }
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "dc:title", "title":
            title = trimmed
        case "dc:date", "date":
            dateStr = trimmed
        case "upnp:class", "class":
            if trimmed.lowercased().contains("video") { isVideo = true }
        case "res":
            if let url = URL(string: trimmed) {
                let u = trimmed.uppercased()
                let p = currentProto.uppercased()
                if u.hasSuffix(".RW2") || p.contains("RAW") || p.contains("RW2") {
                    rawURL = url
                } else if p.contains("JPEG_TN") || p.contains("CAM_TN") || u.contains("/DT") {
                    if thumbURL == nil { thumbURL = url }
                } else if p.contains("CAM_LRGTN") || p.contains("JPEG_MED") || u.contains("/DS") {
                    if previewURL == nil { previewURL = url }
                } else if p.contains("CAM_ORG") || u.contains("/DO") || u.hasSuffix(".JPG") || u.hasSuffix(".JPEG") {
                    if !isVideo && (u.hasSuffix(".JPG") || u.hasSuffix(".JPEG") || p.contains("IMAGE/JPEG")) {
                        if originalJPEGURL == nil { originalJPEGURL = url }
                    }
                }
            }
        case "item":
            if originalJPEGURL == nil && !isVideo {
                originalJPEGURL = previewURL ?? thumbURL
            }
            items.append(LumixSDItem(
                id: itemID,
                title: title.isEmpty ? itemID : title,
                dateString: dateStr,
                isVideo: isVideo,
                thumbURL: thumbURL,
                previewURL: previewURL,
                originalJPEGURL: originalJPEGURL,
                rawURL: rawURL
            ))
            inItem = false
        default:
            break
        }
        buffer = ""
    }
}

// MARK: - Off-Thread Downsampling Decoder (Zero Main-Thread Jank)

private enum FastImageDecoder {
    /// Decodes and downsamples JPEG data directly to display pixel size off the main thread.
    static func decodeDownsampled(data: Data, maxPixelSize: Int) -> UIImage? {
        let cfData = data as CFData
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(cfData, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Visible-First LIFO Thumbnail Pipeline + 2-Tier Memory/Disk Cache

/// Guarantees that ONLY currently visible cells consume the G9's Wi-Fi HTTP slots:
/// - LIFO ordering: most recently scrolled-into-view cells jump to the front.
/// - Instant cancellation: scrolling a cell off-screen cancels its in-flight URLSessionDataTask immediately.
/// - 2-tier cache: instant NSCache RAM hits + persistent Caches/ disk hits (zero Wi-Fi traffic on revisit).
/// - Bandwidth yield: pauses grid thumbnail fetches while a full-res batch download or preview is active.
private actor SDThumbnailPipeline {
    private struct PendingRequest {
        let id: UUID
        let url: URL
        let cacheKey: String
        let maxPixels: Int
        let highPriority: Bool
        let continuation: CheckedContinuation<UIImage?, Never>
    }

    private let memCache = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let session: URLSession
    private let maxConcurrent = 4

    private var queue: [PendingRequest] = []
    private var inFlightTasks: [UUID: URLSessionDataTask] = [:]
    private var activeCount = 0
    private var pausedForDownload = false

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 15
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)

        self.memCache.countLimit = 600
        self.memCache.totalCostLimit = 60 * 1024 * 1024 // ~60 MB decoded thumbnails

        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("LumixG9SDThumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.diskDir = dir
    }

    func setPausedForDownload(_ paused: Bool) {
        pausedForDownload = paused
        if paused {
            // Cancel all normal-priority in-flight grid thumbnails so full-res downloads get 100% Wi-Fi bandwidth
            for (_, task) in inFlightTasks { task.cancel() }
            inFlightTasks.removeAll()
        } else {
            drainQueue()
        }
    }

    func cachedMemoryImage(forKey key: String) -> UIImage? {
        memCache.object(forKey: key as NSString)
    }

    func load(url: URL, cacheKey: String, maxPixels: Int = 320, highPriority: Bool = false) async -> UIImage? {
        // 1. Instant RAM hit (<0.1ms)
        if let hit = memCache.object(forKey: cacheKey as NSString) {
            return hit
        }

        // 2. Fast Disk Cache hit (~1ms, zero Wi-Fi)
        let diskFile = diskPath(for: cacheKey)
        if let data = try? Data(contentsOf: diskFile) {
            let img = await Task.detached(priority: .userInitiated) {
                FastImageDecoder.decodeDownsampled(data: data, maxPixelSize: maxPixels)
            }.value
            if let img {
                let cost = Int(img.size.width * img.size.height * 4)
                memCache.setObject(img, forKey: cacheKey as NSString, cost: cost)
                return img
            }
        }

        // 3. Network fetch scheduled via visible-first LIFO queue with immediate Swift Task cancellation
        let reqID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
                let req = PendingRequest(
                    id: reqID,
                    url: url,
                    cacheKey: cacheKey,
                    maxPixels: maxPixels,
                    highPriority: highPriority,
                    continuation: cont
                )
                if highPriority {
                    queue.append(req) // top of LIFO stack
                } else {
                    queue.append(req)
                }
                drainQueue()
            }
        } onCancel: {
            Task { await self.cancelRequest(id: reqID) }
        }
    }

    private func cancelRequest(id: UUID) {
        if let idx = queue.firstIndex(where: { $0.id == id }) {
            let removed = queue.remove(at: idx)
            removed.continuation.resume(returning: nil)
            return
        }
        if let task = inFlightTasks.removeValue(forKey: id) {
            task.cancel()
        }
    }

    private func drainQueue() {
        while activeCount < maxConcurrent, !queue.isEmpty {
            // If paused for full-res download, only allow highPriority (quick preview) requests
            let pickIndex: Int?
            if let hi = queue.lastIndex(where: { $0.highPriority }) {
                pickIndex = hi
            } else if !pausedForDownload {
                pickIndex = queue.count - 1 // LIFO: newest visible cell first!
            } else {
                pickIndex = nil
            }
            guard let idx = pickIndex else { break }
            let req = queue.remove(at: idx)
            activeCount += 1
            startFetch(req)
        }
    }

    private func startFetch(_ req: PendingRequest) {
        let diskFile = diskPath(for: req.cacheKey)
        let maxPx = req.maxPixels
        let cacheKey = req.cacheKey

        var urlReq = URLRequest(url: req.url)
        urlReq.cachePolicy = .reloadIgnoringLocalCacheData

        let task = session.dataTask(with: urlReq) { [weak self] data, resp, err in
            guard let self else {
                req.continuation.resume(returning: nil)
                return
            }
            let okData: Data? = (err == nil && (resp as? HTTPURLResponse)?.statusCode == 200) ? data : nil

            Task.detached(priority: req.highPriority ? .userInitiated : .utility) {
                var decoded: UIImage?
                if let okData, !okData.isEmpty {
                    decoded = FastImageDecoder.decodeDownsampled(data: okData, maxPixelSize: maxPx)
                    // Persist small thumbnails/previews to disk cache for instant reopen
                    if okData.count <= 400_000 {
                        try? okData.write(to: diskFile, options: .atomic)
                    }
                }
                await self.finishFetch(req: req, cacheKey: cacheKey, image: decoded)
            }
        }
        task.priority = req.highPriority ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
        inFlightTasks[req.id] = task
        task.resume()
    }

    private func finishFetch(req: PendingRequest, cacheKey: String, image: UIImage?) {
        inFlightTasks.removeValue(forKey: req.id)
        activeCount = max(0, activeCount - 1)
        if let image {
            let cost = Int(image.size.width * image.size.height * 4)
            memCache.setObject(image, forKey: cacheKey as NSString, cost: cost)
        }
        req.continuation.resume(returning: image)
        drainQueue()
    }

    private func diskPath(for key: String) -> URL {
        let safe = key.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "?", with: "_")
        return diskDir.appendingPathComponent(safe)
    }

    func pruneDiskCacheIfNeeded(maxBytes: Int64 = 150 * 1024 * 1024) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: diskDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }
        var entries: [(URL, Date, Int64)] = []
        var total: Int64 = 0
        for f in files {
            let rv = try? f.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let sz = Int64(rv?.fileSize ?? 0)
            let dt = rv?.contentModificationDate ?? .distantPast
            entries.append((f, dt, sz))
            total += sz
        }
        guard total > maxBytes else { return }
        for (url, _, sz) in entries.sorted(by: { $0.1 < $1.1 }) {
            try? fm.removeItem(at: url)
            total -= sz
            if total <= maxBytes * 3 / 4 { break }
        }
    }
}

// MARK: - High-Throughput SD Card Media Client

@MainActor
final class LumixMediaClient: ObservableObject {
    @Published var items: [LumixSDItem] = []
    @Published var totalMatches: Int = 0
    @Published var isLoading: Bool = false
    @Published var isDownloading: Bool = false
    @Published var downloadDone: Int = 0
    @Published var downloadTotal: Int = 0
    @Published var speedMBps: Double = 0
    @Published var statusText: String = "Switching G9 to Playback…"
    @Published var errorText: String?

    private var cameraIP: String = "192.168.54.1"
    private var controlURL: URL?
    private var nextEndIndex: Int = 0
    private let initialPageSize = 36
    private let nextPageSize = 60

    private let session: URLSession
    private let thumbPipeline = SDThumbnailPipeline()

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
        Task { await thumbPipeline.pruneDiskCacheIfNeeded() }
    }

    var canLoadMore: Bool { nextEndIndex > 0 && !isLoading }

    func loadInitial(cameraIP: String) async {
        self.cameraIP = cameraIP
        self.items = []
        self.totalMatches = 0
        self.errorText = nil
        self.isLoading = true
        self.statusText = "Reading SD card index…"
        defer { isLoading = false }

        do {
            controlURL = await discoverControlURL(ip: cameraIP)
            // Fast 1-item probe to learn TotalMatches so we fetch NEWEST photos first
            let probe = try await soapBrowse(startIndex: 0, count: 1)
            totalMatches = probe.totalMatches
            guard totalMatches > 0 else {
                statusText = "No photos found on SD card."
                return
            }
            nextEndIndex = totalMatches
            await loadPage(size: initialPageSize)
        } catch {
            errorText = "Could not browse SD card: \(error.localizedDescription)"
            statusText = "SD card browse failed"
        }
    }

    /// Automatically triggered as the user scrolls near the end of loaded items.
    func loadMoreIfNeeded(currentIndex: Int) {
        guard canLoadMore, currentIndex >= max(0, items.count - 18) else { return }
        Task { await loadPage(size: nextPageSize) }
    }

    private func loadPage(size: Int) async {
        guard nextEndIndex > 0 else { return }
        isLoading = true
        defer { isLoading = false }

        let start = max(0, nextEndIndex - size)
        let count = nextEndIndex - start
        do {
            let page = try await soapBrowse(startIndex: start, count: count)
            let parsed = DIDLLiteParser().parse(page.resultXML).filter { !$0.isVideo }
            items.append(contentsOf: parsed.reversed())
            nextEndIndex = start
            statusText = "\(items.count) of \(totalMatches) photos indexed"
        } catch {
            errorText = "Load failed: \(error.localizedDescription)"
        }
    }

    func fetchGridThumbnail(for item: LumixSDItem) async -> UIImage? {
        guard let url = item.displayThumbURL else { return nil }
        return await thumbPipeline.load(url: url, cacheKey: "tn_\(item.title)", maxPixels: 320, highPriority: false)
    }

    func cachedThumbSync(for item: LumixSDItem) async -> UIImage? {
        await thumbPipeline.cachedMemoryImage(forKey: "tn_\(item.title)")
    }

    func fetchHighResPreview(for item: LumixSDItem) async -> UIImage? {
        guard let url = item.displayPreviewURL else { return nil }
        return await thumbPipeline.load(url: url, cacheKey: "pv_\(item.title)", maxPixels: 1920, highPriority: true)
    }

    /// Ultra-fast concurrent batch download (3 parallel workers) directly into iOS Photos Library.
    /// Pauses grid thumbnail traffic while downloading so full-res transfers get 100% of G9 Wi-Fi bandwidth.
    func downloadToPhotos(selected: [LumixSDItem], quality: SDDownloadQuality) async {
        guard !selected.isEmpty, !isDownloading else { return }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            errorText = "Photos access denied. Enable Photos access in iOS Settings."
            return
        }

        isDownloading = true
        await thumbPipeline.setPausedForDownload(true)
        defer {
            isDownloading = false
            Task { await thumbPipeline.setPausedForDownload(false) }
        }

        errorText = nil
        downloadDone = 0
        downloadTotal = selected.count
        speedMBps = 0
        statusText = "Downloading 0 / \(selected.count)…"

        let startTime = CFAbsoluteTimeGetCurrent()
        var totalBytes: Int64 = 0
        var savedCount = 0
        var failedCount = 0

        let maxConcurrent = 3
        let session = self.session

        await withTaskGroup(of: (Int64, Bool).self) { group in
            var idx = 0

            func enqueue(_ item: LumixSDItem) {
                let targetURL: URL?
                let isRAW: Bool
                switch quality {
                case .fullJPEG:
                    targetURL = item.originalJPEGURL ?? item.previewURL
                    isRAW = false
                case .fastPreview:
                    targetURL = item.previewURL ?? item.originalJPEGURL
                    isRAW = false
                case .raw:
                    if let r = item.rawURL {
                        targetURL = r; isRAW = true
                    } else {
                        targetURL = item.originalJPEGURL ?? item.previewURL; isRAW = false
                    }
                }
                let filename = item.title + (isRAW ? ".RW2" : ".JPG")
                group.addTask {
                    guard let url = targetURL else { return (0, false) }
                    do {
                        let (data, resp) = try await session.data(from: url)
                        guard (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
                            return (0, false)
                        }
                        try await Self.saveDataToPhotos(data: data, filename: filename)
                        return (Int64(data.count), true)
                    } catch {
                        return (0, false)
                    }
                }
            }

            while idx < min(maxConcurrent, selected.count) {
                enqueue(selected[idx])
                idx += 1
            }

            for await (bytes, ok) in group {
                totalBytes += bytes
                if ok { savedCount += 1 } else { failedCount += 1 }
                downloadDone = savedCount + failedCount
                let elapsed = max(0.05, CFAbsoluteTimeGetCurrent() - startTime)
                speedMBps = (Double(totalBytes) / 1_048_576.0) / elapsed
                statusText = String(format: "Saved %d / %d  ·  %.1f MB/s", savedCount, downloadTotal, speedMBps)

                if idx < selected.count {
                    enqueue(selected[idx])
                    idx += 1
                }
            }
        }

        let elapsed = max(0.05, CFAbsoluteTimeGetCurrent() - startTime)
        let mb = Double(totalBytes) / 1_048_576.0
        if failedCount == 0 {
            statusText = String(format: "Saved %d photos (%.1f MB in %.1fs · %.1f MB/s)", savedCount, mb, elapsed, mb / elapsed)
        } else {
            statusText = "Saved \(savedCount), \(failedCount) failed"
        }
    }

    private static func saveDataToPhotos(data: Data, filename: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            opts.originalFilename = filename
            req.addResource(with: .photo, data: data, options: opts)
        }
    }

    // MARK: - UPnP Discovery & SOAP Browse

    private func discoverControlURL(ip: String) async -> URL {
        let fallback = URL(string: "http://\(ip):60606/Server0/CDS_control")!
        guard let dddURL = URL(string: "http://\(ip):60606/Server0/ddd") else { return fallback }
        var req = URLRequest(url: dddURL)
        req.timeoutInterval = 1.5
        if let (data, _) = try? await session.data(for: req),
           let xml = String(data: data, encoding: .utf8),
           let range = xml.range(of: "ContentDirectory:1") {
            let tail = xml[range.upperBound...]
            if let s = tail.range(of: "<controlURL>"),
               let e = tail.range(of: "</controlURL>", range: s.upperBound..<tail.endIndex) {
                let path = String(tail[s.upperBound..<e.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if path.hasPrefix("http"), let u = URL(string: path) { return u }
                let slash = path.hasPrefix("/") ? path : "/" + path
                if let u = URL(string: "http://\(ip):60606\(slash)") { return u }
            }
        }
        return fallback
    }

    private func soapBrowse(startIndex: Int, count: Int) async throws -> SOAPBrowseParser {
        let url = controlURL ?? URL(string: "http://\(cameraIP):60606/Server0/CDS_control")!
        let soapBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:Browse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
              <ObjectID>0</ObjectID>
              <BrowseFlag>BrowseDirectChildren</BrowseFlag>
              <Filter>*</Filter>
              <StartingIndex>\(startIndex)</StartingIndex>
              <RequestedCount>\(count)</RequestedCount>
              <SortCriteria></SortCriteria>
            </u:Browse>
          </s:Body>
        </s:Envelope>
        """
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = soapBody.data(using: .utf8)
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"urn:schemas-upnp-org:service:ContentDirectory:1#Browse\"", forHTTPHeaderField: "SOAPACTION")
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "LumixUPnP", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) from G9 media server"])
        }
        let parser = SOAPBrowseParser()
        parser.parse(data)
        return parser
    }
}

// MARK: - Visible-Only Thumbnail Cell (Cancels Immediately on Scroll-Off)

private struct SDThumbCell: View {
    let item: LumixSDItem
    let selected: Bool
    @ObservedObject var media: LumixMediaClient
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(white: 0.11)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.05))
            }

            // RAW badge (bottom-left)
            if item.hasRAW {
                VStack {
                    Spacer()
                    HStack {
                        Text("RAW")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .foregroundColor(.yellow)
                        Spacer()
                    }
                    .padding(5)
                }
            }

            // Selection checkmark (top-right)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.red)
                    .background(Color.white, in: Circle())
                    .padding(6)
            }
        }
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
        .clipped()
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.red : Color.white.opacity(0.12), lineWidth: selected ? 2.5 : 1)
        )
        // SwiftUI automatically cancels `.task(id:)` the instant this cell scrolls off-screen,
        // which triggers SDThumbnailPipeline.cancelRequest -> cancels the in-flight URLSessionDataTask!
        .task(id: item.id) {
            guard image == nil else { return }
            if let loaded = await media.fetchGridThumbnail(for: item) {
                image = loaded
            }
        }
    }
}

// MARK: - Full-Screen Landscape SD Card Photo Browser

struct SDPhotoBrowserView: View {
    @ObservedObject var cam: LumixCameraClient
    @Environment(\.dismiss) private var dismiss

    @StateObject private var media = LumixMediaClient()
    @State private var selectedIDs: Set<String> = []
    @State private var quality: SDDownloadQuality = .fullJPEG
    @State private var previewIndex: Int?
    @State private var previewImage: UIImage?
    @State private var previewLoadingHD: Bool = false
    private let haptic = UISelectionFeedbackGenerator()

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.06).ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                if media.isDownloading {
                    downloadBanner
                }
                if let err = media.errorText {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.yellow)
                        Text(err).font(.caption).foregroundColor(.white)
                        Spacer()
                        Button("Retry") {
                            Task { await media.loadInitial(cameraIP: cam.cameraIP) }
                        }
                        .font(.caption.bold())
                        .foregroundColor(.yellow)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.red.opacity(0.25))
                }

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(Array(media.items.enumerated()), id: \.element.id) { idx, item in
                            SDThumbCell(item: item, selected: selectedIDs.contains(item.id), media: media)
                                .onAppear {
                                    // Seamless infinite-scroll metadata pagination
                                    media.loadMoreIfNeeded(currentIndex: idx)
                                }
                                .onTapGesture {
                                    haptic.selectionChanged()
                                    if selectedIDs.contains(item.id) {
                                        selectedIDs.remove(item.id)
                                    } else {
                                        selectedIDs.insert(item.id)
                                    }
                                }
                                .onLongPressGesture(minimumDuration: 0.28) {
                                    haptic.selectionChanged()
                                    openPreview(index: idx)
                                }
                        }
                    }
                    .padding(12)

                    if media.isLoading {
                        ProgressView(media.items.isEmpty ? media.statusText : "Loading older photos…")
                            .tint(.white)
                            .foregroundColor(.white.opacity(0.75))
                            .padding(.vertical, media.items.isEmpty ? 60 : 18)
                    }
                }
            }

            if let idx = previewIndex, media.items.indices.contains(idx) {
                quickPreviewOverlay(index: idx, item: media.items[idx])
            }
        }
        .statusBarHidden(true)
        .task {
            let ok = await cam.enterPlaybackMode()
            if ok {
                await media.loadInitial(cameraIP: cam.cameraIP)
            } else {
                media.errorText = "Could not switch DC-G9 to Playback mode. Check Wi-Fi connection."
            }
        }
        .onDisappear {
            Task { await cam.resumeLiveView() }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            Button {
                haptic.selectionChanged()
                dismiss()
            } label: {
                Label("Live View", systemImage: "chevron.left")
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundColor(.white)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("SD CARD PHOTOS")
                    .font(.caption.bold().monospaced())
                    .foregroundColor(.white)
                Text(media.statusText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer()

            Picker("Quality", selection: $quality) {
                ForEach(SDDownloadQuality.allCases) { q in
                    Text(q.rawValue).tag(q)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 270)

            Button("Latest 10") {
                haptic.selectionChanged()
                selectedIDs = Set(media.items.prefix(10).map(\.id))
            }
            .font(.caption.bold())
            .padding(.horizontal, 10).padding(.vertical, 8)
            .foregroundColor(.white)
            .background(Color.white.opacity(0.12), in: Capsule())
            .disabled(media.items.isEmpty || media.isDownloading)

            Button(selectedIDs.isEmpty ? "All" : "Clear") {
                haptic.selectionChanged()
                if selectedIDs.isEmpty {
                    selectedIDs = Set(media.items.map(\.id))
                } else {
                    selectedIDs.removeAll()
                }
            }
            .font(.caption.bold())
            .padding(.horizontal, 10).padding(.vertical, 8)
            .foregroundColor(.white)
            .background(Color.white.opacity(0.12), in: Capsule())
            .disabled(media.items.isEmpty || media.isDownloading)

            Button {
                haptic.selectionChanged()
                let chosen = media.items.filter { selectedIDs.contains($0.id) }
                Task { await media.downloadToPhotos(selected: chosen, quality: quality) }
            } label: {
                Label(
                    selectedIDs.isEmpty ? "Save" : "Save (\(selectedIDs.count))",
                    systemImage: "arrow.down.circle.fill"
                )
                .font(.caption.bold())
                .padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundColor(.white)
                .background(selectedIDs.isEmpty || media.isDownloading ? Color.gray.opacity(0.35) : Color.red, in: Capsule())
            }
            .disabled(selectedIDs.isEmpty || media.isDownloading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color(white: 0.09))
        .overlay(Divider().background(Color.white.opacity(0.12)), alignment: .bottom)
    }

    private var downloadBanner: some View {
        VStack(spacing: 4) {
            ProgressView(value: Double(media.downloadDone), total: Double(max(1, media.downloadTotal)))
                .tint(.red)
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(Color(white: 0.08))
    }

    // MARK: - Progressive Swipeable Preview (Instant Thumb -> High-Priority HD Upgrade)

    private func openPreview(index: Int) {
        guard media.items.indices.contains(index) else { return }
        previewIndex = index
        let item = media.items[index]
        previewLoadingHD = true
        Task {
            // Frame 0: show already-cached grid thumbnail immediately (zero black flash)
            if let cached = await media.cachedThumbSync(for: item) {
                if previewIndex == index { previewImage = cached }
            } else {
                previewImage = nil
            }
            // Frame 1: high-priority CAM_LRGTN upgrade jumps ahead of background grid thumbnails
            if let hd = await media.fetchHighResPreview(for: item) {
                if previewIndex == index {
                    previewImage = hd
                    previewLoadingHD = false
                }
            } else {
                if previewIndex == index { previewLoadingHD = false }
            }
            // Pre-warm next neighbor preview silently
            if media.items.indices.contains(index + 1) {
                _ = await media.fetchHighResPreview(for: media.items[index + 1])
            }
        }
    }

    private func quickPreviewOverlay(index: Int, item: LumixSDItem) -> some View {
        ZStack {
            Color.black.opacity(0.94).ignoresSafeArea()
                .onTapGesture { previewIndex = nil }

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text(item.title + (item.hasRAW ? " · RAW+JPG" : " · JPG"))
                        .font(.caption.bold().monospaced())
                        .foregroundColor(.white)
                    if previewLoadingHD {
                        ProgressView().scaleEffect(0.75).tint(.white)
                    }
                    Spacer()
                    Button {
                        haptic.selectionChanged()
                        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) }
                        else { selectedIDs.insert(item.id) }
                    } label: {
                        Label(selectedIDs.contains(item.id) ? "Selected" : "Select",
                              systemImage: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .font(.caption.bold())
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(Color.white.opacity(0.14), in: Capsule())
                            .foregroundColor(.white)
                    }
                    Button {
                        haptic.selectionChanged()
                        Task { await media.downloadToPhotos(selected: [item], quality: quality) }
                    } label: {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color.red, in: Capsule())
                            .foregroundColor(.white)
                    }
                    Button {
                        previewIndex = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
                .padding(.horizontal, 18)

                ZStack {
                    if let img = previewImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .cornerRadius(8)
                            .padding(.horizontal, 52)
                    } else {
                        ProgressView("Loading preview…").tint(.white).foregroundColor(.white)
                    }

                    // Left / Right quick navigation arrows
                    HStack {
                        if index > 0 {
                            Button {
                                haptic.selectionChanged()
                                openPreview(index: index - 1)
                            } label: {
                                Image(systemName: "chevron.left.circle.fill")
                                    .font(.title)
                                    .foregroundColor(.white.opacity(0.75))
                                    .padding(12)
                            }
                        }
                        Spacer()
                        if index + 1 < media.items.count {
                            Button {
                                haptic.selectionChanged()
                                openPreview(index: index + 1)
                            } label: {
                                Image(systemName: "chevron.right.circle.fill")
                                    .font(.title)
                                    .foregroundColor(.white.opacity(0.75))
                                    .padding(12)
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .gesture(
                    DragGesture(minimumDistance: 36)
                        .onEnded { v in
                            if v.translation.width < -36, index + 1 < media.items.count {
                                haptic.selectionChanged()
                                openPreview(index: index + 1)
                            } else if v.translation.width > 36, index > 0 {
                                haptic.selectionChanged()
                                openPreview(index: index - 1)
                            }
                        }
                )
            }
            .padding(.vertical, 12)
        }
    }
}
