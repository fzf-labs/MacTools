import Darwin
import Foundation

struct LANHTTPRequest: Equatable, Sendable {
    let method: String
    let path: String
    let headers: [String: String]

    static func parse(_ header: String) -> LANHTTPRequest? {
        let lines = header.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, let target = parts.dropFirst().first else { return nil }
        let rawTarget = String(target)
        guard rawTarget.hasPrefix("/"), !rawTarget.contains("\\"), !rawTarget.contains("\0") else { return nil }
        let path = String(rawTarget.split(separator: "?", maxSplits: 1)[0])
        guard let decoded = path.removingPercentEncoding, !decoded.contains("\0"), !decoded.contains("\\") else {
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            headers[name] = value
        }
        return LANHTTPRequest(method: String(parts[0]).uppercased(), path: decoded, headers: headers)
    }
}

enum LANHTTPResponsePlan: Equatable {
    case bytes(status: Int, headers: [String: String], body: Data)
    case file(status: Int, headers: [String: String], url: URL, offset: UInt64, length: UInt64)
    case zip(headers: [String: String], members: [LANZipMember], contentLength: UInt64)

    var status: Int {
        switch self {
        case let .bytes(status, _, _): status
        case let .file(status, _, _, _, _): status
        case .zip: 200
        }
    }

    var headers: [String: String] {
        switch self {
        case let .bytes(_, headers, _): headers
        case let .file(_, headers, _, _, _): headers
        case let .zip(headers, _, _): headers
        }
    }
}

enum LANFileShareHTTP {
    static func plan(for request: LANHTTPRequest, files: [LANShareFile]) -> LANHTTPResponsePlan {
        guard request.method == "GET" || request.method == "HEAD" else {
            return message(405, "Method not allowed", extra: ["Allow": "GET, HEAD"])
        }
        switch route(request.path) {
        case .index:
            let body = Data(indexHTML(files: files).utf8)
            return request.method == "HEAD"
                ? message(200, "", contentType: "text/html; charset=utf-8", length: body.count)
                : message(200, body, contentType: "text/html; charset=utf-8")
        case .archive:
            return archive(files, head: request.method == "HEAD")
        case let .file(id):
            guard let file = files.first(where: { $0.id == id }) else { return message(404, "Not found") }
            return filePlan(file, request: request)
        case .notFound:
            return message(404, "Not found")
        }
    }

    static func indexHTML(files: [LANShareFile]) -> String {
        let locale = Locale(identifier: "zh-Hans")
        let archiveAvailable = zipMembers(files).flatMap(LANZipArchive.contentLength(members:)) != nil && !files.isEmpty
        let archive = archiveAvailable
            ? "<p class=\"actions\"><a class=\"all\" href=\"/archive.zip\"><span data-zh>\(escape(PageCopy.chinese.downloadAll))</span><span data-en>\(escape(PageCopy.english.downloadAll))</span></a></p>"
            : ""
        let list = files.isEmpty
            ? "<p class=\"empty\"><span data-zh>\(escape(PageCopy.chinese.empty))</span><span data-en>\(escape(PageCopy.english.empty))</span></p>"
            : fileListHTML(files: files, locale: locale)
        return """
        <!DOCTYPE html>
        <html lang="zh-Hans">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(PageCopy.chinese.title))</title>
        <style>
        :root { color-scheme: light dark; }
        body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "Helvetica Neue", sans-serif; background: canvas; color: canvastext; }
        main { max-width: 40rem; margin: 0 auto; padding: 1.5rem 1.25rem 4rem; }
        .lang { display: flex; justify-content: flex-end; gap: 0.25rem; margin: 0 0 1.25rem; }
        .lang button { border: 0; background: transparent; color: inherit; font: inherit; padding: 0.2rem 0.55rem; border-radius: 999px; cursor: pointer; }
        .lang button[aria-pressed="true"] { background: color-mix(in srgb, canvastext 10%, canvas); font-weight: 650; }
        html:not([lang="en"]) [data-en] { display: none; }
        html[lang="en"] [data-zh] { display: none; }
        h1 { font-size: 1.75rem; font-weight: 650; letter-spacing: -0.02em; margin: 0; }
        .lead { margin: 0.4rem 0 0; color: color-mix(in srgb, canvastext 62%, transparent); line-height: 1.4; }
        .actions { margin: 1.25rem 0 0.25rem; }
        a.all { display: inline-flex; align-items: center; text-decoration: none; background: #007aff; color: white; border-radius: 980px; padding: 0.45rem 0.95rem; font-weight: 600; }
        a.all:focus-visible, a.download:focus-visible, .lang button:focus-visible { outline: 2px solid #007aff; outline-offset: 2px; }
        .files { list-style: none; padding: 0; margin: 0.75rem 0 0; }
        .row:hover { background: color-mix(in srgb, canvastext 6%, canvas); }
        .row { display: flex; align-items: center; gap: 0.75rem; min-height: 2.4rem; padding: 0.2rem 0.45rem; border-radius: 8px; }
        .name { overflow-wrap: anywhere; }
        small { flex: none; margin-left: auto; color: color-mix(in srgb, canvastext 55%, transparent); font-variant-numeric: tabular-nums; }
        a.download { flex: none; text-decoration: none; color: inherit; border: 1px solid color-mix(in srgb, canvastext 22%, transparent); border-radius: 999px; padding: 0.12rem 0.6rem; font-size: 0.85rem; }
        @media (hover: hover) {
          a.download { opacity: 0; pointer-events: none; }
          .row:hover a.download, .row:focus-within a.download { opacity: 1; pointer-events: auto; }
        }
        .empty { margin-top: 1.5rem; }
        </style>
        </head>
        <body><main>
        <div class="lang" role="group" aria-label="Language">
        <button type="button" data-lang="zh" aria-pressed="true">中文</button>
        <button type="button" data-lang="en" aria-pressed="false">English</button>
        </div>
        <h1><span data-zh>\(escape(PageCopy.chinese.title))</span><span data-en>\(escape(PageCopy.english.title))</span></h1>
        <p class="lead"><span data-zh>\(escape(PageCopy.chinese.subtitle))</span><span data-en>\(escape(PageCopy.english.subtitle))</span></p>
        \(archive)
        \(list)
        <script>
        (function () {
          var key = "lan-file-share.language";
          var titles = { zh: "\(escape(PageCopy.chinese.title))", en: "\(escape(PageCopy.english.title))" };
          function apply(lang) {
            var english = lang === "en";
            document.documentElement.lang = english ? "en" : "zh-Hans";
            document.title = titles[english ? "en" : "zh"];
            var buttons = document.querySelectorAll(".lang button");
            for (var i = 0; i < buttons.length; i++) {
              buttons[i].setAttribute("aria-pressed", buttons[i].getAttribute("data-lang") === (english ? "en" : "zh") ? "true" : "false");
            }
            try { localStorage.setItem(key, english ? "en" : "zh"); } catch (error) {}
          }
          var requested = new URLSearchParams(location.search).get("lang");
          var stored = null;
          try { stored = localStorage.getItem(key); } catch (error) {}
          apply(requested === "en" || (requested !== "zh" && stored === "en") ? "en" : "zh");
          var controls = document.querySelectorAll(".lang button");
          for (var i = 0; i < controls.length; i++) {
            controls[i].addEventListener("click", function (event) { apply(event.currentTarget.getAttribute("data-lang")); });
          }
        }());
        </script>
        </main></body></html>
        """
    }

    private static func fileListHTML(files: [LANShareFile], locale: Locale) -> String {
        let rows = files.map { "<li>\(fileRow($0, locale: locale))</li>" }.joined()
        return "<ul class=\"files\">\(rows)</ul>"
    }

    private static func fileRow(_ file: LANShareFile, locale: Locale) -> String {
        let name = (file.relativePath as NSString).lastPathComponent
        return """
        <div class="row"><span class="name">\(escape(name))</span><small>\(escape(displayBytes(file.byteCount, locale: locale)))</small><a class="download" href="/f/\(escape(file.id))"><span data-zh>\(escape(PageCopy.chinese.download))</span><span data-en>\(escape(PageCopy.english.download))</span></a></div>
        """
    }

    static func headerData(status: Int, headers: [String: String]) -> Data {
        let reason: String = switch status {
        case 200: "OK"
        case 206: "Partial Content"
        case 400: "Bad Request"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 413: "Payload Too Large"
        case 416: "Range Not Satisfiable"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        default: "Error"
        }
        var lines = ["HTTP/1.1 \(status) \(reason)"]
        var fields = headers
        fields["Connection"] = "close"
        fields["Cache-Control"] = fields["Cache-Control"] ?? "no-store"
        fields["X-Content-Type-Options"] = "nosniff"
        for key in fields.keys.sorted() {
            lines.append("\(key): \(fields[key] ?? "")")
        }
        lines.append("")
        lines.append("")
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    private enum Route {
        case index
        case archive
        case file(String)
        case notFound
    }

    private static func route(_ path: String) -> Route {
        if path == "/" || path == "/index.html" { return .index }
        let parts = path.split(separator: "/").map(String.init)
        if parts.contains(where: { $0 == ".." || $0 == "." }) { return .notFound }
        if parts.count == 1, parts[0] == "archive.zip" { return .archive }
        if parts.count == 2, parts[0] == "f", !parts[1].isEmpty { return .file(parts[1]) }
        return .notFound
    }

    private static func filePlan(_ file: LANShareFile, request: LANHTTPRequest) -> LANHTTPResponsePlan {
        guard let size = regularFileSize(at: file.fileURL) else { return message(404, "Not found") }
        let disposition = contentDisposition(filename: file.relativePath)
        var headers = downloadHeaders(contentType: "application/octet-stream", disposition: disposition, length: size)
        headers["Accept-Ranges"] = "bytes"
        guard let rangeHeader = request.headers["range"] else {
            return request.method == "HEAD"
                ? .file(status: 200, headers: headers, url: file.fileURL, offset: 0, length: 0)
                : .file(status: 200, headers: headers, url: file.fileURL, offset: 0, length: size)
        }
        guard let range = byteRange(rangeHeader, size: size) else {
            return message(416, "Range not satisfiable", extra: ["Content-Range": "bytes */\(size)"])
        }
        let length = range.upperBound - range.lowerBound
        headers["Content-Length"] = String(length)
        headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)"
        return .file(
            status: 206,
            headers: headers,
            url: file.fileURL,
            offset: range.lowerBound,
            length: request.method == "HEAD" ? 0 : length
        )
    }

    private static func archive(_ files: [LANShareFile], head: Bool) -> LANHTTPResponsePlan {
        guard !files.isEmpty, let members = zipMembers(files), let length = LANZipArchive.contentLength(members: members) else {
            return message(413, "These files are too large to download together. Download them individually.")
        }
        let headers = downloadHeaders(contentType: "application/zip", disposition: "attachment; filename=\"files.zip\"", length: length)
        return head
            ? message(200, "", contentType: "application/zip", length: Int(length), extra: ["Content-Disposition": headers["Content-Disposition"] ?? ""])
            : .zip(headers: headers, members: members, contentLength: length)
    }

    private static func zipMembers(_ files: [LANShareFile]) -> [LANZipMember]? {
        LANZipNames.uniqued(files)
    }

    static func byteRange(_ header: String, size: UInt64) -> Range<UInt64>? {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = trimmed.dropFirst("bytes=".count)
        guard !spec.contains(","), let separator = spec.firstIndex(of: "-") else { return nil }
        let startText = spec[..<separator]
        let endText = spec[spec.index(after: separator)...]
        if startText.isEmpty {
            guard let suffix = UInt64(endText), suffix > 0 else { return nil }
            let length = min(suffix, size)
            return (size - length)..<size
        }
        guard let start = UInt64(startText), start < size else { return nil }
        let endInclusive: UInt64
        if endText.isEmpty {
            endInclusive = size - 1
        } else if let end = UInt64(endText), end >= start {
            endInclusive = min(end, size - 1)
        } else {
            return nil
        }
        return start..<(endInclusive + 1)
    }

    static func regularFileSize(at url: URL) -> UInt64? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else { return nil }
        return UInt64(info.st_size)
    }

    private static func downloadHeaders(contentType: String, disposition: String, length: UInt64) -> [String: String] {
        [
            "Content-Type": contentType,
            "Content-Disposition": disposition,
            "Content-Length": String(length),
            "Cache-Control": "no-store",
        ]
    }

    private static func message(
        _ status: Int,
        _ text: String,
        contentType: String = "text/plain; charset=utf-8",
        length: Int? = nil,
        extra: [String: String] = [:]
    ) -> LANHTTPResponsePlan {
        let body = Data(text.utf8)
        return message(status, body, contentType: contentType, length: length, extra: extra)
    }

    private static func message(
        _ status: Int,
        _ body: Data,
        contentType: String,
        length: Int? = nil,
        extra: [String: String] = [:]
    ) -> LANHTTPResponsePlan {
        var headers = extra
        headers["Content-Type"] = contentType
        headers["Content-Length"] = String(length ?? body.count)
        headers["Cache-Control"] = "no-store"
        return .bytes(status: status, headers: headers, body: body)
    }

    private static func contentDisposition(filename: String) -> String {
        let base = (filename as NSString).lastPathComponent
        let fallbackScalars = base.unicodeScalars.map { scalar -> Character in
            let value = scalar.value
            if (32..<127).contains(value), scalar != "\"", scalar != "\\" { return Character(scalar) }
            return "_"
        }
        let fallback = String(fallbackScalars).isEmpty ? "download" : String(fallbackScalars)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = base.addingPercentEncoding(withAllowedCharacters: allowed) ?? "download"
        return "attachment; filename=\"\(fallback)\"; filename*=UTF-8''\(encoded)"
    }

    private static func displayBytes(_ bytes: Int64, locale: Locale) -> String {
        bytes.formatted(.byteCount(style: .file).locale(locale))
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private enum PageCopy {
    struct Text {
        let title: String
        let subtitle: String
        let downloadAll: String
        let download: String
        let empty: String
    }

    static let chinese = Text(
        title: "局域网文件",
        subtitle: "将鼠标移到文件上，再点下载。停止分享后链接会失效。",
        downloadAll: "下载全部",
        download: "下载",
        empty: "没有正在分享的文件。"
    )
    static let english = Text(
        title: "Shared files",
        subtitle: "Move the pointer over a file, then choose Download. These links stop working when sharing ends.",
        downloadAll: "Download all",
        download: "Download",
        empty: "Nothing is being shared."
    )
}
