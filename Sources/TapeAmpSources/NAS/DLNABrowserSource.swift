import Foundation

/// Discovered UPnP / DLNA MediaServer on the local LAN.
public struct DLNADiscoveredServer: Identifiable, Sendable, Equatable {
    public let id: String
    public let friendlyName: String
    public let locationURL: URL
    public let contentDirectoryControlURL: URL
    public let manufacturer: String

    public init(id: String, friendlyName: String, locationURL: URL, contentDirectoryControlURL: URL, manufacturer: String = "") {
        self.id = id
        self.friendlyName = friendlyName
        self.locationURL = locationURL
        self.contentDirectoryControlURL = contentDirectoryControlURL
        self.manufacturer = manufacturer
    }
}

/// Pure Swift DLNA / UPnP MediaServer discovery (SSDP multicast 239.255.255.250:1900)
/// and SOAP ContentDirectory:1 Browse client with lossless HTTP Range streaming.
public final class DLNABrowserSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let session: URLSession
    private let cache: RemoteStreamCache

    public init(config: RemoteSourceConfig, session: URLSession = .shared, cache: RemoteStreamCache = .shared) {
        self.config = config
        self.session = session
        self.cache = cache
    }

    // MARK: - SSDP Multicast Discovery on LAN

    public static func discoverMediaServers(timeoutSeconds: Double = 2.5, session: URLSession = .shared) async -> [DLNADiscoveredServer] {
        let locations: [URL] = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Self.sendSSDPMSearch(timeoutSeconds: timeoutSeconds)
                continuation.resume(returning: found)
            }
        }

        var servers: [DLNADiscoveredServer] = []
        var seen: Set<String> = []
        for loc in locations {
            if let srv = try? await Self.fetchDeviceDescription(locationURL: loc, session: session) {
                if !seen.contains(srv.id) {
                    seen.insert(srv.id)
                    servers.append(srv)
                }
            }
        }
        return servers
    }

    private static func sendSSDPMSearch(timeoutSeconds: Double) -> [URL] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = in_port_t(1900).bigEndian
        inet_pton(AF_INET, "239.255.255.250", &dest.sin_addr)

        let msearch =
            "M-SEARCH * HTTP/1.1\r\n" +
            "HOST: 239.255.255.250:1900\r\n" +
            "MAN: \"ssdp:discover\"\r\n" +
            "MX: 2\r\n" +
            "ST: urn:schemas-upnp-org:device:MediaServer:1\r\n\r\n"

        _ = msearch.withCString { cstr in
            withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, cstr, strlen(cstr), 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var foundURLs: Set<URL> = []
        let deadline = CFAbsoluteTimeGetCurrent() + timeoutSeconds
        var buf = [UInt8](repeating: 0, count: 4096)

        while CFAbsoluteTimeGetCurrent() < deadline {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { continue }
            if let text = String(bytes: buf[0..<n], encoding: .utf8) ?? String(bytes: buf[0..<n], encoding: .isoLatin1),
               let url = parseSSDPLocation(from: text) {
                foundURLs.insert(url)
            }
        }
        return Array(foundURLs)
    }

    public static func parseSSDPLocation(from response: String) -> URL? {
        for line in response.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("location:") {
                let raw = trimmed.dropFirst("location:".count).trimmingCharacters(in: .whitespaces)
                if let url = URL(string: raw) { return url }
            }
        }
        return nil
    }

    public static func fetchDeviceDescription(locationURL: URL, session: URLSession = .shared) async throws -> DLNADiscoveredServer? {
        let (data, _) = try await session.data(from: locationURL)
        return parseDeviceDescriptionXML(data, locationURL: locationURL)
    }

    public static func parseDeviceDescriptionXML(_ data: Data, locationURL: URL) -> DLNADiscoveredServer? {
        let parser = SimpleXMLTagExtractor()
        guard let doc = parser.parse(data: data) else { return nil }
        let friendlyName = doc.firstValue(forTag: "friendlyName") ?? (locationURL.host ?? "DLNA MediaServer")
        let udn = doc.firstValue(forTag: "UDN") ?? locationURL.absoluteString
        let manufacturer = doc.firstValue(forTag: "manufacturer") ?? ""

        // Locate ContentDirectory service controlURL
        for svc in doc.elements(named: "service") {
            let serviceType = svc.firstValue(forTag: "serviceType") ?? ""
            if serviceType.contains("ContentDirectory") {
                if let ctrlPath = svc.firstValue(forTag: "controlURL"),
                   let ctrlURL = URL(string: ctrlPath, relativeTo: locationURL)?.absoluteURL {
                    return DLNADiscoveredServer(
                        id: udn,
                        friendlyName: friendlyName,
                        locationURL: locationURL,
                        contentDirectoryControlURL: ctrlURL,
                        manufacturer: manufacturer
                    )
                }
            }
        }
        return nil
    }

    // MARK: - RemoteSourceProvider

    public func testConnection() async throws -> String {
        let rootEntries = try await listDirectory(path: "0")
        return "DLNA 媒体服务器连接成功（根目录含 \(rootEntries.count) 项）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        guard let controlURL = URL(string: config.endpointURL) else {
            throw AudioSourceError.invalidURL(config.endpointURL)
        }
        let objectId = (path.isEmpty || path == "/") ? "0" : path

        let soapBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:Browse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
              <ObjectID>\(xmlEscape(objectId))</ObjectID>
              <BrowseFlag>BrowseDirectChildren</BrowseFlag>
              <Filter>*</Filter>
              <StartingIndex>0</StartingIndex>
              <RequestedCount>500</RequestedCount>
              <SortCriteria></SortCriteria>
            </u:Browse>
          </s:Body>
        </s:Envelope>
        """

        var req = URLRequest(url: controlURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"urn:schemas-upnp-org:service:ContentDirectory:1#Browse\"", forHTTPHeaderField: "SOAPACTION")
        req.httpBody = soapBody.data(using: .utf8)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw AudioSourceError.httpError(code, "DLNA Browse 请求失败")
        }

        return Self.parseBrowseSOAPResponse(data, sourceId: config.id)
    }

    public static func parseBrowseSOAPResponse(_ soapData: Data, sourceId: String) -> [RemoteEntry] {
        let extractor = SimpleXMLTagExtractor()
        guard let soapDoc = extractor.parse(data: soapData),
              let didlString = soapDoc.firstValue(forTag: "Result"),
              let didlData = didlString.data(using: .utf8),
              let didlDoc = extractor.parse(data: didlData) else {
            return []
        }

        var results: [RemoteEntry] = []

        for container in didlDoc.elements(named: "container") {
            let objId = container.attributes["id"] ?? UUID().uuidString
            let rawTitle = container.firstValue(forTag: "title") ?? "Folder"
            let title = RemoteTextSanitizer.repairMojibakeIfNeeded(rawTitle)
            results.append(RemoteEntry(
                id: "\(sourceId):dlna:\(objId)",
                name: title.isEmpty ? rawTitle : title,
                path: objId,
                isDirectory: true
            ))
        }

        for item in didlDoc.elements(named: "item") {
            // Strictly filter out non-audio DLNA items (videoItem / imageItem / photo)
            let upnpClass = (item.firstValue(forTag: "class") ?? "").lowercased()
            if !upnpClass.isEmpty && !upnpClass.contains("audio") {
                continue
            }

            let objId = item.attributes["id"] ?? UUID().uuidString
            let rawTitle = item.firstValue(forTag: "title") ?? "Untitled"
            let title = {
                let r = RemoteTextSanitizer.repairMojibakeIfNeeded(rawTitle)
                return r.isEmpty ? rawTitle : r
            }()
            let artist = item.firstValue(forTag: "artist").map(RemoteTextSanitizer.repairMojibakeIfNeeded)
                ?? item.firstValue(forTag: "creator").map(RemoteTextSanitizer.repairMojibakeIfNeeded)
            let album = item.firstValue(forTag: "album").map(RemoteTextSanitizer.repairMojibakeIfNeeded)
            let artStr = item.firstValue(forTag: "albumArtURI")
            let artURL = artStr.flatMap { URL(string: $0) }

            // Prefer lossless audio <res> element when multiple transcodes exist
            let resElems = item.elements(named: "res")
            let chosenRes = resElems.first(where: {
                let proto = ($0.attributes["protocolInfo"] ?? "").lowercased()
                return proto.contains("flac") || proto.contains("wav") || proto.contains("lpcm") || proto.contains("dsf")
            }) ?? resElems.first(where: {
                let proto = ($0.attributes["protocolInfo"] ?? "").lowercased()
                return proto.contains("audio/")
            }) ?? resElems.first

            guard let streamStr = chosenRes?.text.trimmingCharacters(in: .whitespacesAndNewlines),
                  let streamURL = URL(string: streamStr) else {
                continue
            }
            let protoInfo = (chosenRes?.attributes["protocolInfo"] ?? "").lowercased()
            if upnpClass.isEmpty && !protoInfo.isEmpty && !protoInfo.contains("audio/") {
                continue
            }

            let size = chosenRes?.attributes["size"].flatMap { Int64($0) }
            let dur = chosenRes?.attributes["duration"].flatMap { parseDLNADuration($0) }
            let ext = Self.inferAudioExtension(streamURL: streamURL, protocolInfo: protoInfo)
            let filename = "\(title).\(ext)"

            results.append(RemoteEntry(
                id: "\(sourceId):dlna:\(objId)",
                name: filename,
                path: objId,
                isDirectory: false,
                size: size,
                title: title,
                artist: (artist?.isEmpty == false) ? artist : nil,
                album: (album?.isEmpty == false) ? album : nil,
                duration: dur,
                coverURL: artURL,
                directStreamURL: streamURL,
                // Persist audio stream URL inside extraId so TrackRecord.remoteDirectURL stays dedicated to cover art!
                extraId: streamURL.absoluteString
            ))
        }
        return results
    }

    private static func inferAudioExtension(streamURL: URL, protocolInfo: String) -> String {
        let urlExt = streamURL.pathExtension.lowercased()
        if RemoteEntry.supportedAudioExtensions.contains(urlExt) {
            return urlExt
        }
        if protocolInfo.contains("flac") { return "flac" }
        if protocolInfo.contains("wav") || protocolInfo.contains("lpcm") || protocolInfo.contains("l16") { return "wav" }
        if protocolInfo.contains("mpeg") || protocolInfo.contains("mp3") { return "mp3" }
        if protocolInfo.contains("mp4") || protocolInfo.contains("m4a") || protocolInfo.contains("aac") { return "m4a" }
        if protocolInfo.contains("ape") { return "ape" }
        if protocolInfo.contains("dsf") || protocolInfo.contains("dsd") { return "dsf" }
        if protocolInfo.contains("ogg") { return "ogg" }
        if protocolInfo.contains("opus") { return "opus" }
        return "mp3"
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let resolvedURL: URL?
        if let direct = entry.directStreamURL {
            resolvedURL = direct
        } else if let extra = entry.extraId, extra.hasPrefix("http"), let u = URL(string: extra) {
            resolvedURL = u
        } else {
            resolvedURL = nil
        }
        guard let url = resolvedURL else {
            throw AudioSourceError.notFound("DLNA 条目缺少音频流 URL")
        }
        let raw = ExpiringURLByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            url: url,
            knownSize: entry.size,
            session: session
        )
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }

    private static func parseDLNADuration(_ str: String) -> Double? {
        // Format: H:MM:SS.mmm
        let parts = str.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else { return nil }
        return h * 3600 + m * 60 + s
    }

    private func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// Lightweight namespace-agnostic DOM XML helper used cleanly by DLNA, WebDAV, and S3 XML parsers.
public final class SimpleXMLElement {
    public let name: String
    public var attributes: [String: String]
    public var text: String = ""
    public var children: [SimpleXMLElement] = []

    public init(name: String, attributes: [String: String] = [:]) {
        self.name = SimpleXMLElement.stripNamespace(name)
        self.attributes = attributes
    }

    public static func stripNamespace(_ raw: String) -> String {
        if let idx = raw.lastIndex(of: ":") {
            return String(raw[raw.index(after: idx)...])
        }
        return raw
    }

    public func elements(named tag: String) -> [SimpleXMLElement] {
        var found: [SimpleXMLElement] = []
        let target = SimpleXMLElement.stripNamespace(tag).lowercased()
        for child in children {
            if child.name.lowercased() == target {
                found.append(child)
            }
            found.append(contentsOf: child.elements(named: tag))
        }
        return found
    }

    public func directChildren(named tag: String) -> [SimpleXMLElement] {
        let target = SimpleXMLElement.stripNamespace(tag).lowercased()
        return children.filter { $0.name.lowercased() == target }
    }

    public func firstValue(forTag tag: String) -> String? {
        elements(named: tag).first?.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public final class SimpleXMLTagExtractor: NSObject, XMLParserDelegate {
    private var stack: [SimpleXMLElement] = []
    private var root: SimpleXMLElement?

    private static let gb18030Encoding: String.Encoding = {
        let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String.Encoding(rawValue: cfEnc)
    }()

    /// Sanitizes raw XML bytes before passing to strict Foundation `XMLParser`:
    /// - Strips illegal XML 1.0 control bytes (< 0x20 except tab/LF/CR)
    /// - Repairs raw GBK/GB18030 byte sequences embedded inside `encoding="utf-8"` responses
    ///   (common in MiniDLNA / OpenWrt / NAS media servers, e.g. raw GBK MP3 titles!)
    public static func sanitizeXMLData(_ data: Data) -> Data {
        let hasIllegalControl = data.contains { $0 < 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }
        let isValidUTF8 = (String(data: data, encoding: .utf8) != nil)
        if isValidUTF8 && !hasIllegalControl {
            return data
        }

        let bytes = [UInt8](data)
        let n = bytes.count
        var out = Data()
        out.reserveCapacity(n + 64)

        func utf8SequenceLength(at idx: Int) -> Int {
            let b0 = bytes[idx]
            if b0 < 0x80 { return 1 }
            if (b0 & 0xE0) == 0xC0, idx + 1 < n {
                let b1 = bytes[idx + 1]
                if b0 >= 0xC2 && (b1 & 0xC0) == 0x80 { return 2 }
            } else if (b0 & 0xF0) == 0xE0, idx + 2 < n {
                let b1 = bytes[idx + 1], b2 = bytes[idx + 2]
                let validB1 = (b0 == 0xE0) ? (b1 >= 0xA0 && b1 <= 0xBF)
                    : (b0 == 0xED) ? (b1 >= 0x80 && b1 <= 0x9F)
                    : ((b1 & 0xC0) == 0x80)
                if validB1 && (b2 & 0xC0) == 0x80 { return 3 }
            } else if (b0 & 0xF8) == 0xF0, idx + 3 < n {
                let b1 = bytes[idx + 1], b2 = bytes[idx + 2], b3 = bytes[idx + 3]
                let validB1 = (b0 == 0xF0) ? (b1 >= 0x90 && b1 <= 0xBF)
                    : (b0 == 0xF4) ? (b1 >= 0x80 && b1 <= 0x8F)
                    : (b0 <= 0xF4 && (b1 & 0xC0) == 0x80)
                if validB1 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 { return 4 }
            }
            return 0
        }

        var i = 0
        while i < n {
            let b = bytes[i]
            if b < 0x20 {
                if b == 0x09 || b == 0x0A || b == 0x0D { out.append(b) }
                i += 1
                continue
            }
            if b < 0x80 {
                out.append(b)
                i += 1
                continue
            }
            // Check if a contiguous non-ASCII run is valid UTF-8 or raw GBK/GB18030
            var runEnd = i
            while runEnd < n && bytes[runEnd] >= 0x80 {
                runEnd += 1
            }
            let runData = Data(bytes[i..<runEnd])
            // Prefer UTF-8 if the entire high-byte run decodes cleanly as UTF-8
            if String(data: runData, encoding: .utf8) != nil {
                out.append(runData)
            } else if let gbkStr = String(data: runData, encoding: gb18030Encoding),
                      let utf8 = gbkStr.data(using: .utf8) {
                out.append(utf8)
            } else {
                // Byte-by-byte mixed fallback
                var j = i
                while j < runEnd {
                    let uLen = utf8SequenceLength(at: j)
                    if uLen > 0 && j + uLen <= runEnd {
                        out.append(contentsOf: bytes[j..<(j + uLen)])
                        j += uLen
                    } else if j + 1 < runEnd,
                              let s = String(data: Data(bytes[j..<(j + 2)]), encoding: gb18030Encoding),
                              let u = s.data(using: .utf8) {
                        out.append(u)
                        j += 2
                    } else {
                        j += 1
                    }
                }
            }
            i = runEnd
        }
        return out
    }

    public func parse(data: Data) -> SimpleXMLElement? {
        stack.removeAll()
        root = nil
        let cleanData = Self.sanitizeXMLData(data)
        let parser = XMLParser(data: cleanData)
        parser.delegate = self
        guard parser.parse() else { return nil }
        return root
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let elem = SimpleXMLElement(name: elementName, attributes: attributeDict)
        if let parent = stack.last {
            parent.children.append(elem)
        } else {
            root = elem
        }
        stack.append(elem)
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text.append(string)
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }
}
