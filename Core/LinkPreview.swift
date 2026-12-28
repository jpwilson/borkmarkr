import Foundation

/// Fetches real title, author and thumbnail for a link.
///
/// This is what turns a brk from a URL slug into a card. Before this, an X post
/// saved as `x.com/user/status/123` got the title **"Status"** — the last
/// readable path component — which is worse than useless.
///
/// Three sources, cheapest first:
///
/// 1. **oEmbed** — YouTube, TikTok and X publish a documented JSON endpoint:
///    title or caption, creator, thumbnail (TikTok, YouTube) and post date
///    (X). No key, no login, explicitly for this.
/// 2. **Open Graph** — most of the web, including many social pages, ships
///    `og:title` / `og:image` / `og:description` in the first few KB of HTML.
/// 3. **Slug fallback** — what we had, now the last resort rather than the
///    only resort.
///
/// **What doesn't work, honestly.** Instagram gates its oEmbed endpoint behind
/// app review and serves a login wall to unauthenticated requests, so an
/// Instagram post usually returns no metadata and keeps the gradient cover.
/// TikTok's oEmbed stopped giving the caption, creator and cover in December
/// 2026; the public page still holds them (`parseTikTokPage`). Nothing
/// here scrapes past a login or pretends to be a browser; that would break
/// their terms and would be fragile anyway. The honest position is: good
/// previews where the platform publishes them, graceful gradients where it
/// doesn't.
enum LinkPreview {

    struct Result: Sendable {
        var title: String?
        var author: String?
        /// `og:description`. On Instagram and TikTok this is the full caption
        /// with its hashtags — the part of a post that says what it is about,
        /// where the title says who posted it. Retained when useful.
        var description: String?
        var imageURL: URL?
        var durationSeconds: Int?
        var publishedAt: Date?
    }

    /// Only the first 64KB is read — Open Graph tags live in `<head>`, and some
    /// pages are many megabytes.
    private static let maxBytes = 64 * 1024
    private static let timeout: TimeInterval = 8

    /// - Parameter pageWait: how long an X post waits for X's page once
    ///   its oEmbed has answered.
    static func fetch(for url: URL, pageWait: Duration = .milliseconds(1500)) async -> Result {
        // Both at once: one after the other, each with its own timeout, a
        // login-walled page kept the Add sheet on "Reading the link…" for
        // up to sixteen seconds.
        let ogTask = Task {
            Platform.detect(from: url) == .tiktok ? await fetchTikTokPage(url) : await fetchOpenGraph(for: url)
        }
        return await withTaskCancellationHandler {
            await fetch(url, page: ogTask, pageWait: pageWait)
        } onCancel: {
            ogTask.cancel()
        }
    }

    private static func fetch(_ url: URL, page ogTask: Task<Result?, Never>, pageWait: Duration) async -> Result {
        let platform = Platform.detect(from: url)
        let oembed = await fetchOEmbed(for: url)

        // When TikTok's oEmbed has the caption there is no need for its
        // page. Since December 2026 it usually hasn't, and the page has.
        if let oembed, platform == .tiktok {
            ogTask.cancel()
            return oembed
        }

        // X's oEmbed has the words, the name and the handle but no picture.
        // X's page has the picture (a photo, a video's poster, or for a
        // text-only post the author's avatar) and the exact time. It is
        // waited on briefly, never long.
        if let oembed, platform == .x {
            let og = await value(of: ogTask, within: pageWait)
            return mergedX(oembed: oembed, page: og)
        }

        // YouTube's oEmbed has no upload date, so it is merged with Open
        // Graph / JSON-LD to fill in "posted".
        let og = await ogTask.value
        var result = oembed ?? og ?? Result()
        if result.title == nil { result.title = og?.title }
        if result.author == nil { result.author = og?.author }
        if result.description == nil { result.description = og?.description }
        if result.imageURL == nil { result.imageURL = og?.imageURL }
        if result.durationSeconds == nil { result.durationSeconds = og?.durationSeconds }
        if result.publishedAt == nil { result.publishedAt = og?.publishedAt }
        return result
    }

    /// An X post read both ways: words, name and handle from oEmbed; the
    /// picture, the time and any video length from X's page. The page's own
    /// title and description ("Name (@handle) on X") are not used.
    static func mergedX(oembed: Result, page: Result?) -> Result {
        var result = oembed
        if let image = page?.imageURL { result.imageURL = image }
        if let posted = page?.publishedAt { result.publishedAt = posted }
        if result.durationSeconds == nil { result.durationSeconds = page?.durationSeconds }
        return result
    }

    /// A task's answer, or `nil` once `limit` has passed (the task is then
    /// cancelled).
    private static func value(of task: Task<Result?, Never>, within limit: Duration) async -> Result? {
        await withTaskGroup(of: Result?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            task.cancel()
            return first
        }
    }

    /// `fetch`, but never longer than `limit`: `nil` when time ran out.
    ///
    /// For the Add sheet, which someone is watching. A login wall or a slow
    /// page must not hold "Reading the link…" — after the limit the sheet
    /// opens on what the link itself says, and the bork's preview is filled
    /// in after it is saved, the way a share's is.
    static func fetch(for url: URL, within limit: Duration) async -> Result? {
        // An X post's page gets a share of the limit, not all of it, so a
        // slow page costs the picture rather than the whole read. The
        // Library reads it again later with the full wait.
        let pageWait = min(.milliseconds(1500), limit / 3)
        return await withTaskGroup(of: Result?.self) { group in
            group.addTask { await fetch(for: url, pageWait: pageWait) }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - oEmbed

    private static func oembedEndpoint(for url: URL) -> URL? {
        let encoded = url.absoluteString.addingPercentEncoding(
            withAllowedCharacters: .alphanumerics
        ) ?? ""
        switch Platform.detect(from: url) {
        case .youtube, .shorts:
            return URL(string: "https://www.youtube.com/oembed?format=json&url=\(encoded)")
        case .tiktok:
            return URL(string: "https://www.tiktok.com/oembed?url=\(encoded)")
        case .x:
            return URL(string: "https://publish.x.com/oembed?omit_script=1&dnt=true&url=\(encoded)")
        default:
            return nil
        }
    }

    private static func fetchOEmbed(for url: URL) async -> Result? {
        let platform = Platform.detect(from: url)
        // `vm.tiktok.com/ZT…` and `/t/ZT…` share links carry no video id;
        // oEmbed wants the page they redirect to. Only this request uses it —
        // the saved link, and so the bork's identity, stay as shared.
        let target = platform == .tiktok ? await resolvedShortLink(url) : url
        guard let endpoint = oembedEndpoint(for: target),
              let data = try? await load(endpoint) else { return nil }
        return parseOEmbed(data, platform: platform)
    }

    /// The oEmbed half, separated from the network so it can be tested
    /// against the platforms' published sample responses.
    static func parseOEmbed(_ data: Data, platform: Platform) -> Result? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var result = Result()
        let name = (json["author_name"] as? String)?.trimmed

        switch platform {
        case .tiktok:
            // The title *is* the caption, hashtags and all — which is what
            // files a TikTok, so it is the description too.
            let caption = (json["title"] as? String)?.trimmed
            result.title = caption
            result.description = caption
            if let id = (json["author_unique_id"] as? String)?.trimmed {
                result.author = "@" + id
            } else if let name, !Platform.isSiteName(name) {
                result.author = name
            }
            if let thumb = json["thumbnail_url"] as? String { result.imageURL = URL(string: thumb) }
            return (result.title == nil && result.imageURL == nil) ? nil : result

        case .x:
            // No title or image: the post is in `html`, a blockquote of the
            // text, "— Name (@handle)", and a link whose text is the date.
            guard let html = json["html"] as? String,
                  let body = firstCapture(#"<p[^>]*>([\s\S]*?)</p>"#, in: html)
                    .map(plainText)?.trimmed
            else { return nil }
            result.description = body
            let handle = (json["author_url"] as? String)
                .flatMap(URL.init(string:))?.lastPathComponent.trimmed
            result.author = handle.map { "@" + $0 } ?? name
            // Shaped like X's own og:title, which the cards already know how
            // to turn back into the post text.
            result.title = "\(name ?? handle ?? "Post") on X: \"\(body)\""
            if let date = firstCapture(#"<a[^>]*>([A-Z][a-z]+ \d{1,2}, \d{4})</a>\s*</blockquote>"#, in: html) {
                let format = DateFormatter()
                format.locale = Locale(identifier: "en_US_POSIX")
                format.dateFormat = "MMMM d, yyyy"
                result.publishedAt = format.date(from: date)
            }
            return result

        default:
            result.title = (json["title"] as? String)?.trimmed
            if let name, !Platform.isSiteName(name) { result.author = name }
            if let thumb = json["thumbnail_url"] as? String { result.imageURL = URL(string: thumb) }
            return result.title == nil ? nil : result
        }
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let captured = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[captured])
    }

    /// Tags out, `<br>` to a newline, entities decoded.
    private static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .decodedHTMLEntities
    }

    /// Where a TikTok share link lands. Headers only — the body of the page
    /// is never read.
    private static func resolvedShortLink(_ url: URL) async -> URL {
        let host = url.host?.lowercased() ?? ""
        guard host.hasPrefix("vm.") || host.hasPrefix("vt.") || url.path.hasPrefix("/t/") else { return url }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("bookmarker/0.1 (link preview)", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await URLSession.shared.bytes(for: request),
              let landed = response.url, landed.path.contains("/video/") || landed.path.contains("/photo/")
        else { return url }
        return landed
    }

    // MARK: - TikTok's page

    /// The post sits as JSON about 400KB into TikTok's page, which has no
    /// Open Graph tags. Mirrors supabase/functions/_shared/tiktok-post.mjs.
    private static let tikTokPageBytes = 1024 * 1024

    private static func fetchTikTokPage(_ url: URL) async -> Result? {
        guard let (data, landed) = try? await loadPage(url, limit: tikTokPageBytes) else { return nil }
        return parseTikTokPage(html: String(decoding: data, as: UTF8.self), landed: landed)
    }

    /// Caption, creator, cover, length and date, when the page's post is the
    /// one its address names. Otherwise the address still names the creator.
    /// Never the page's own title, "TikTok - Make Your Day".
    static func parseTikTokPage(html: String, landed: URL) -> Result? {
        let parts = landed.pathComponents.filter { $0 != "/" }
        var result = Result()
        var handle = Platform.handle(in: landed)
        if parts.count >= 3, ["video", "photo"].contains(parts[1]),
           let item = tikTokItem(in: html), item["id"] as? String == parts[2] {
            result.description = (item["desc"] as? String)?.trimmed
            if let id = ((item["author"] as? [String: Any])?["uniqueId"] as? String)?.trimmed { handle = "@" + id }
            let video = item["video"] as? [String: Any]
            let photos = (item["imagePost"] as? [String: Any])?["images"] as? [[String: Any]]
            let photo = ((photos?.first?["imageURL"] as? [String: Any])?["urlList"] as? [String])?.first
            result.imageURL = ((video?["cover"] as? String)?.trimmed ?? photo).flatMap(URL.init(string:))
            if let seconds = (video?["duration"] as? NSNumber)?.intValue, seconds > 0 { result.durationSeconds = seconds }
            let made = (item["createTime"] as? NSNumber)?.doubleValue ?? Double(item["createTime"] as? String ?? "") ?? 0
            if made > 0 { result.publishedAt = Date(timeIntervalSince1970: made) }
        }
        result.author = handle
        result.title = result.description ?? handle.map { "\($0) on TikTok" }
        return result.title == nil ? nil : result
    }

    private static func tikTokItem(in html: String) -> [String: Any]? {
        guard let id = html.range(of: #"id="__UNIVERSAL_DATA_FOR_REHYDRATION__""#),
              let open = html.range(of: ">", range: id.upperBound..<html.endIndex),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let json = try? JSONSerialization.jsonObject(with: Data(html[open.upperBound..<close.lowerBound].utf8)) as? [String: Any],
              let scope = json["__DEFAULT_SCOPE__"] as? [String: Any],
              let detail = scope["webapp.video-detail"] as? [String: Any],
              let info = detail["itemInfo"] as? [String: Any] else { return nil }
        return info["itemStruct"] as? [String: Any]
    }

    // MARK: - Open Graph

    private static func fetchOpenGraph(for url: URL) async -> Result? {
        guard let data = try? await load(url),
              let html = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
        else { return nil }
        return parse(html: html, base: url)
    }

    /// The Open Graph half, separated from the network so it can be exercised
    /// on macOS against a saved page. `nil` when the page said nothing usable.
    static func parse(html: String, base url: URL) -> Result? {
        var result = Result()
        result.title = meta(in: html, property: "og:title")
            ?? meta(in: html, property: "twitter:title")
            ?? titleTag(in: html)
        result.description = meta(in: html, property: "og:description")
            ?? meta(in: html, property: "twitter:description")
            ?? meta(in: html, property: "description")
        let site = meta(in: html, property: "og:site_name")
        let pageAuthor = meta(in: html, property: "author")
        if let pageAuthor, !Platform.isSiteName(pageAuthor) {
            result.author = pageAuthor
        } else if let site, !Platform.isSiteName(site) {
            result.author = site
        }
        if let image = meta(in: html, property: "og:image")
            ?? meta(in: html, property: "twitter:image") {
            result.imageURL = URL(string: image, relativeTo: url)?.absoluteURL
        }
        if let seconds = meta(in: html, property: "og:video:duration"), let value = Int(seconds) {
            result.durationSeconds = value
        }
        result.publishedAt = publishedDate(in: html)
        return (result.title == nil && result.description == nil && result.imageURL == nil && result.publishedAt == nil) ? nil : result
    }

    /// article:published_time, JSON-LD uploadDate / datePublished.
    /// Instagram and TikTok almost never emit these to an anonymous fetch.
    private static func publishedDate(in html: String) -> Date? {
        let metaKeys = [
            "article:published_time",
            "og:article:published_time",
            "datePublished",
            "pubdate",
        ]
        for key in metaKeys {
            if let raw = meta(in: html, property: key), let date = parseDate(raw) {
                return date
            }
        }
        let jsonKeys = [
            "\"uploadDate\"\\s*:\\s*\"([^\"]+)\"",
            "\"datePublished\"\\s*:\\s*\"([^\"]+)\"",
        ]
        for pattern in jsonKeys {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, range: range),
               match.numberOfRanges > 1,
               let captured = Range(match.range(at: 1), in: html),
               let date = parseDate(String(html[captured])) {
                return date
            }
        }
        return nil
    }

    private static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: trimmed) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: trimmed) { return date }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: String(trimmed.prefix(10)))
    }

    /// Deliberately a regex rather than a full HTML parse: we want four tags
    /// from the head of a document that is often malformed, and pulling in a
    /// parser for that is not a good trade.
    private static func meta(in html: String, property: String) -> String? {
        let patterns = [
            "<meta[^>]+(?:property|name)=[\"']\(property)[\"'][^>]+content=[\"']([^\"']+)[\"']",
            "<meta[^>]+content=[\"']([^\"']+)[\"'][^>]+(?:property|name)=[\"']\(property)[\"']",
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            else { continue }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            if let match = regex.firstMatch(in: html, range: range),
               match.numberOfRanges > 1,
               let captured = Range(match.range(at: 1), in: html) {
                return String(html[captured]).decodedHTMLEntities.trimmed
            }
        }
        return nil
    }

    private static func titleTag(in html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "<title[^>]*>([^<]+)</title>",
                                                   options: .caseInsensitive) else { return nil }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              match.numberOfRanges > 1,
              let captured = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[captured]).decodedHTMLEntities.trimmed
    }

    // MARK: - Networking

    private static func load(_ url: URL) async throws -> Data {
        try await loadPage(url, limit: maxBytes).data
    }

    /// The first `limit` bytes, and the address they came from in the end.
    private static func loadPage(_ url: URL, limit: Int) async throws -> (data: Data, landed: URL) {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        // Identify honestly. Spoofing a browser UA to get past a block is both
        // a terms violation and something that silently breaks.
        request.setValue("bookmarker/0.1 (link preview)", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/json", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit { break }
        }
        return (data, response.url ?? url)
    }
}

private extension String {
    var trimmed: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Titles routinely arrive as `Fitness &amp; Health &#8212; Guide`, and
    /// Instagram in particular emits hex entities: `&#x201c;I&#x2019;m
    /// stronger&#x201d;`. Handling only the named set left that raw on screen.
    ///
    /// So: named entities first, then *any* numeric (`&#8217;`) or hex
    /// (`&#x2019;`) reference by code point, rather than an ever-growing lookup
    /// table that's always missing the one you just hit.
    var decodedHTMLEntities: String {
        var out = self
        let named = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
                     "&apos;": "'", "&nbsp;": " ", "&hellip;": "…",
                     "&mdash;": "—", "&ndash;": "–", "&rsquo;": "’",
                     "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”"]
        for (entity, replacement) in named {
            out = out.replacingOccurrences(of: entity, with: replacement)
        }

        guard out.contains("&#"),
              let regex = try? NSRegularExpression(pattern: "&#([xX]?)([0-9a-fA-F]+);")
        else { return out }

        // Replace back-to-front so earlier ranges stay valid.
        let range = NSRange(out.startIndex..<out.endIndex, in: out)
        for match in regex.matches(in: out, range: range).reversed() {
            guard
                let full = Range(match.range, in: out),
                let prefixRange = Range(match.range(at: 1), in: out),
                let digitsRange = Range(match.range(at: 2), in: out)
            else { continue }

            let isHex = !out[prefixRange].isEmpty
            let digits = String(out[digitsRange])
            guard
                let value = UInt32(digits, radix: isHex ? 16 : 10),
                let scalar = Unicode.Scalar(value)
            else { continue }

            out.replaceSubrange(full, with: String(Character(scalar)))
        }
        return out
    }
}
