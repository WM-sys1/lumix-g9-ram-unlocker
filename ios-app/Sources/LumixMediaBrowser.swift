import SwiftUI
import UIKit
import Photos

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
    private var currentElement = ""
    private var buffer = ""

    func parse(_ data: Data) {
        let p = XMLParser(data: data)
        p.delegate = self
        p.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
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
        currentElement = ""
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

    private var currentElement = ""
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
        currentElement = elementName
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
            // Fallback if camera only exposed one JPEG URL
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
        currentElement = ""
        buffer = ""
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
    private let pageSize = 48

    private let session: URLSession
    let thumbCache = NSCache<NSString, UIImage>()

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
        thumbCache.countLimit = 400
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
            // Fast 1-item probe to learn TotalMatches so we can fetch NEWEST photos first
            let probe = try await soapBrowse(startIndex: 0, count: 1)
            totalMatches = probe.totalMatches
            guard totalMatches > 0 else {
                statusText = "No photos found on SD card."
                return
            }
            nextEndIndex = totalMatches
            await loadNextPage()
        } catch {
            errorText = "Could not browse SD card: \(error.localizedDescription)"
            statusText = "SD card browse failed"
        }
    }

    func loadNextPage() async {
        guard nextEndIndex > 0 else { return }
        isLoading = true
        defer { isLoading = false }

        let start = max(0, nextEndIndex - pageSize)
        let count = nextEndIndex - start
        do {
            let page = try await soapBrowse(startIndex: start, count: count)
            let parsed = DIDLLiteParser().parse(page.resultXML).filter { !$0.isVideo }
            // Reverse so newest photo appears top-left
            items.append(contentsOf: parsed.reversed())
            nextEndIndex = start
            statusText = "\(items.count) of \(totalMatches) items loaded"
        } catch {
            errorText = "Load failed: \(error.localizedDescription)"
        }
    }

    func fetchThumbnail(for url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let cached = thumbCache.object(forKey: key) { return cached }
        do {
            let (data, resp) = try await session.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let img = UIImage(data: data) else { return nil }
            thumbCache.setObject(img, forKey: key)
            return img
        } catch {
            return nil
        }
    }

    /// Ultra-fast concurrent batch download (3 parallel workers) directly into iOS Photos Library.
    func downloadToPhotos(selected: [LumixSDItem], quality: SDDownloadQuality) async {
        guard !selected.isEmpty, !isDownloading else { return }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            errorText = "Photos access denied. Enable Photos access in iOS Settings."
            return
        }

        isDownloading = true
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
                        try await Self.saveDataToPhotos(data: data, filename: filename, isRAW: isRAW)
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
        isDownloading = false
    }

    private static func saveDataToPhotos(data: Data, filename: String, isRAW: Bool) async throws {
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

// MARK: - Thumbnail Cell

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
                ProgressView().tint(.white.opacity(0.4))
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
        .task(id: item.id) {
            if let url = item.displayThumbURL {
                image = await media.fetchThumbnail(for: url)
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
    @State private var previewItem: LumixSDItem?
    @State private var previewImage: UIImage?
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
                        ForEach(media.items) { item in
                            SDThumbCell(item: item, selected: selectedIDs.contains(item.id), media: media)
                                .onTapGesture {
                                    haptic.selectionChanged()
                                    if selectedIDs.contains(item.id) {
                                        selectedIDs.remove(item.id)
                                    } else {
                                        selectedIDs.insert(item.id)
                                    }
                                }
                                .onLongPressGesture {
                                    haptic.selectionChanged()
                                    openPreview(item)
                                }
                        }
                    }
                    .padding(12)

                    if media.canLoadMore {
                        Button {
                            Task { await media.loadNextPage() }
                        } label: {
                            Text("Load Older Photos (\(media.totalMatches - media.items.count) remaining)")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .padding(.bottom, 20)
                    } else if media.isLoading && media.items.isEmpty {
                        ProgressView(media.statusText)
                            .tint(.white)
                            .foregroundColor(.white.opacity(0.8))
                            .padding(.top, 60)
                    }
                }
            }

            if let item = previewItem {
                quickPreviewOverlay(item)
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

    private func openPreview(_ item: LumixSDItem) {
        previewItem = item
        previewImage = nil
        Task {
            if let url = item.displayPreviewURL {
                previewImage = await media.fetchThumbnail(for: url)
            }
        }
    }

    private func quickPreviewOverlay(_ item: LumixSDItem) -> some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
                .onTapGesture { previewItem = nil }

            VStack(spacing: 12) {
                HStack {
                    Text(item.title + (item.hasRAW ? " · RAW+JPG" : " · JPG"))
                        .font(.caption.bold().monospaced())
                        .foregroundColor(.white)
                    Spacer()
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
                        previewItem = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
                .padding(.horizontal, 18)

                if let img = previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .cornerRadius(8)
                        .padding(.horizontal, 18)
                } else {
                    Spacer()
                    ProgressView("Loading preview…").tint(.white).foregroundColor(.white)
                    Spacer()
                }
            }
            .padding(.vertical, 12)
        }
    }
}
