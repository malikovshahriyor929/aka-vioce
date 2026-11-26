import AppKit
import Foundation
import PDFKit

/// A web page used to answer a question.
struct WebSource: Sendable, Equatable, Identifiable {
    var id: URL { url }
    let title: String
    let url: URL
    var snippet: String
    var text: String = ""
}

/// A longer answer: a sentence or two to say, and the full text for the
/// answer card, with the sources it came from.
struct KnowledgeAnswer: Sendable, Equatable {
    var title: String
    var spoken: String
    var body: String
    var sources: [WebSource]
    var origin: String
}

// MARK: - Web search and reading

enum WebResearch {
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// Web results for `query`: DuckDuckGo, or Wikipedia when that fails.
    static func search(_ query: String, language: SpokenLanguage, limit: Int = 5) async -> [WebSource] {
        let results = await duckDuckGo(query, limit: limit)
        if !results.isEmpty { return results }
        return await wikipedia(query, language: language, limit: min(limit, 3))
    }

    static func duckDuckGo(_ query: String, limit: Int) async -> [WebSource] {
        guard let url = URL(string: "https://html.duckduckgo.com/html/") else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "q", value: query)]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return [] }
        return parseDuckDuckGo(html, limit: limit)
    }

    static func parseDuckDuckGo(_ html: String, limit: Int) -> [WebSource] {
        let linkPattern = #"class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#
        let snippetPattern = #"class="result__snippet"[^>]*>(.*?)</a>"#
        let links = matches(linkPattern, in: html)
        let snippets = matches(snippetPattern, in: html).map { plainText($0[0]) }
        var results: [WebSource] = []
        for (index, link) in links.enumerated() {
            guard var target = URL(string: decodeEntities(link[0])) else { continue }
            // Some results come wrapped in a redirect: //duckduckgo.com/l/?uddg=<url>
            if target.host?.contains("duckduckgo.com") == true || link[0].hasPrefix("//") {
                guard let components = URLComponents(string: link[0].hasPrefix("//") ? "https:" + link[0] : link[0]),
                      let real = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
                      let decoded = URL(string: real) else { continue }
                target = decoded
            }
            guard target.scheme?.hasPrefix("http") == true, !target.absoluteString.contains("duckduckgo.com/y.js") else { continue }
            let title = plainText(link[1])
            results.append(WebSource(title: title.isEmpty ? (target.host ?? "") : title, url: target, snippet: index < snippets.count ? snippets[index] : ""))
            if results.count >= limit { break }
        }
        return results
    }

    static func wikipedia(_ query: String, language: SpokenLanguage, limit: Int) async -> [WebSource] {
        let code = language == .uzbek ? "uz" : language == .russian ? "ru" : "en"
        var components = URLComponents(string: "https://\(code).wikipedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: query), URLQueryItem(name: "srlimit", value: String(limit)),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("VoicePilotMac/1.0", forHTTPHeaderField: "User-Agent")
        struct Response: Decodable {
            struct Query: Decodable { struct Hit: Decodable { let title: String; let snippet: String }; let search: [Hit] }
            let query: Query?
        }
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return (decoded.query?.search ?? []).compactMap { hit in
            let path = hit.title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? hit.title
            guard let page = URL(string: "https://\(code).wikipedia.org/wiki/\(path)") else { return nil }
            return WebSource(title: hit.title, url: page, snippet: plainText(hit.snippet))
        }
    }

    /// The readable text of a page: scripts, menus and markup removed.
    static func readableText(of url: URL, maxCharacters: Int = 4_000) async -> String? {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              (http.value(forHTTPHeaderField: "Content-Type") ?? "text/html").contains("html"),
              data.count < 3_000_000 else { return nil }
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let text = htmlToText(html)
        return text.isEmpty ? nil : String(text.prefix(maxCharacters))
    }

    static func htmlToText(_ html: String) -> String {
        var text = html
        for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "aside", "form", "iframe"] {
            text = text.replacingOccurrences(of: "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: #"<(br|/p|/div|/li|/h[1-6]|/tr|/section|/article)\b[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = plainText(text, keepNewlines: true)
        // Keep lines that read like content, not menus.
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 40 || ($0.count >= 15 && $0.hasSuffix(".")) }
        return lines.joined(separator: "\n")
    }

    static func plainText(_ html: String, keepNewlines: Bool = false) -> String {
        let stripped = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let decoded = decodeEntities(stripped)
        let spaces = decoded.replacingOccurrences(of: keepNewlines ? "[ \\t\\r\\f]+" : "\\s+", with: " ", options: .regularExpression)
        return spaces.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, value) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " "), ("&mdash;", "—"), ("&ndash;", "–")] {
            result = result.replacingOccurrences(of: entity, with: value)
        }
        if let regex = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let range = NSRange(result.startIndex..., in: result)
            for match in regex.matches(in: result, range: range).reversed() {
                guard let whole = Range(match.range, in: result), let digits = Range(match.range(at: 2), in: result) else { continue }
                let hex = Range(match.range(at: 1), in: result).map { !result[$0].isEmpty } ?? false
                if let code = UInt32(result[digits], radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                    result.replaceSubrange(whole, with: String(Character(scalar)))
                }
            }
        }
        return result
    }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { match in
            (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
}

// MARK: - What the user is reading

@MainActor
enum DocumentReader {
    /// The fullest text of what is on screen: the PDF file, the web page
    /// itself, or else everything OCR read off the screen.
    static func read(_ snapshot: ScreenSnapshot) async -> (text: String, origin: String) {
        if let url = snapshot.documentURL, url.pathExtension.lowercased() == "pdf", let pdf = PDFDocument(url: url) {
            var text = ""
            for index in 0..<min(pdf.pageCount, 20) {
                text += (pdf.page(at: index)?.string ?? "") + "\n"
                if text.count > 12_000 { break }
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count > 200 {
                return (String(text.prefix(12_000)), "PDF “\(url.lastPathComponent)”")
            }
        }
        if let bundleID = snapshot.activeBundleIdentifier, let page = browserURL(bundleID),
           let text = await WebResearch.readableText(of: page, maxCharacters: 10_000), overlaps(text, snapshot.screenText) {
            return (text, "page \(page.host ?? page.absoluteString)")
        }
        return (snapshot.screenText, "screen")
    }

    /// The front tab's address in a browser (asks for Automation once).
    static func browserURL(_ bundleID: String) -> URL? {
        let script: String
        switch bundleID {
        case "com.apple.Safari":
            script = "tell application id \"com.apple.Safari\" to return URL of front document"
        case "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi":
            script = "tell application id \"\(bundleID)\" to return URL of active tab of front window"
        default:
            return nil
        }
        var error: NSDictionary?
        guard let value = NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue, error == nil,
              let url = URL(string: value), url.scheme?.hasPrefix("http") == true else { return nil }
        return url
    }

    /// The fetched page is the one on screen (not a sign-in page instead).
    static func overlaps(_ page: String, _ screen: String) -> Bool {
        func words(_ text: String) -> Set<String> {
            Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 5 })
        }
        let seen = words(screen)
        guard seen.count >= 10 else { return true }
        let shared = seen.intersection(words(page))
        return Double(shared.count) / Double(seen.count) >= 0.25
    }
}

// MARK: - Explaining and researching

@MainActor
enum KnowledgeAssistant {
    static func explain(question: String, snapshot: ScreenSnapshot, language: SpokenLanguage, configuration: CompanionBrainConfiguration) async -> KnowledgeAnswer? {
        let document = await DocumentReader.read(snapshot)
        guard document.text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 else { return nil }
        let system = """
        You explain what is on the user's screen, like a patient expert friend. You get the text of the page, document or screen they are looking at.
        Write two parts with no headings or separators. First: one or two short sentences that will be read aloud: plain words, no markdown, no lists. Then one empty line. Then the explanation: short paragraphs or "- " bullet points, at most 180 words, simple words, key terms in **bold**.
        If the user asked something specific, answer exactly that from the text. Only use what the text says; if something is missing, say so.
        \(CompanionPrompt.languageInstruction(for: language))
        """
        let user = """
        The user asked: "\(question)"
        App: \(snapshot.activeApplication)\(snapshot.windowTitle.isEmpty ? "" : " — \(snapshot.windowTitle)")
        Source: \(document.origin)

        Text:
        <<<
        \(document.text)
        >>>
        """
        guard let output = await complete(system: system, user: user, configuration: configuration) else { return nil }
        let parts = split(output)
        let title = snapshot.windowTitle.isEmpty ? snapshot.activeApplication : snapshot.windowTitle
        return KnowledgeAnswer(title: title.isEmpty ? "On your screen" : title, spoken: parts.spoken, body: parts.body, sources: [], origin: document.origin)
    }

    static func research(query rawQuery: String, language: SpokenLanguage, configuration: CompanionBrainConfiguration) async -> KnowledgeAnswer? {
        let query = searchQuery(from: rawQuery)
        var sources = await WebResearch.search(query, language: language, limit: 5)
        guard !sources.isEmpty else { return nil }
        // Read the top pages at the same time.
        let top = Array(sources.prefix(3))
        let texts = await withTaskGroup(of: (Int, String?).self) { group in
            for (index, source) in top.enumerated() {
                group.addTask { (index, await WebResearch.readableText(of: source.url, maxCharacters: 3_500)) }
            }
            var collected = [String?](repeating: nil, count: top.count)
            for await (index, text) in group { collected[index] = text }
            return collected
        }
        for (index, text) in texts.enumerated() { sources[index].text = text ?? "" }
        let numbered = sources.enumerated().map { index, source in
            let body = source.text.isEmpty ? source.snippet : source.text
            return "[\(index + 1)] \(source.title) (\(source.url.host ?? ""))\n\(body)"
        }.joined(separator: "\n\n")

        let system = """
        You research questions for the user. Answer using only the numbered sources below.
        Write two parts with no headings or separators. First: one or two short sentences that answer the question, to be read aloud: plain words, no citations, no markdown. Then one empty line. Then the details: short paragraphs or "- " bullet points, at most 200 words, with citations like [1] or [2] after the facts they support. Key terms in **bold**.
        If the sources do not answer the question, say so plainly instead of guessing. Today is \(CompanionPrompt.nowDescription(Date())).
        \(CompanionPrompt.languageInstruction(for: language))
        """
        let user = "Question: \(rawQuery)\n\nSources:\n\(numbered)"
        guard let output = await complete(system: system, user: user, configuration: configuration) else { return nil }
        let parts = split(output)
        return KnowledgeAnswer(title: query.prefix(1).uppercased() + query.dropFirst(), spoken: parts.spoken, body: parts.body, sources: sources, origin: "web")
    }

    /// "Can you research the best laptops for students" → "best laptops for students".
    static func searchQuery(from request: String) -> String {
        var text = " " + request.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        let fillers = [
            " can you ", " could you ", " please ", " for me ", " research ", " look up ", " search the web for ", " search the internet for ",
            " search for ", " find out ", " google ", " tell me ", " internetdan qidir ", " internetdan ", " qidirib ber ", " izlab top ",
            " найди в интернете ", " поищи ", " узнай "
        ]
        for filler in fillers {
            text = text.replacingOccurrences(of: filler, with: " ", options: .caseInsensitive)
        }
        let cleaned = text.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
        return cleaned.isEmpty ? request : cleaned
    }

    /// First paragraph is spoken; the rest goes on the card.
    static func split(_ output: String) -> (spoken: String, body: String) {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
            // gpt-oss cites as 【1】 or 【1†source】; show [1].
            .replacingOccurrences(of: #"【(\d+)[^】]*】"#, with: "[$1]", options: .regularExpression)
            .replacingOccurrences(of: #"^(Part 1|First|Spoken)[^:\n]*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        // Drop separators and labels a model may add ("---", "**Details**").
        let cleaned = text.components(separatedBy: "\n").filter { line in
            let bare = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            if bare.range(of: #"^[-_=]{3,}$"#, options: .regularExpression) != nil { return false }
            return !["reading card", "reading card:", "details", "details:", "explanation", "explanation:", "spoken", "spoken:", "summary", "summary:"].contains(bare)
        }.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        let paragraphs = cleaned.components(separatedBy: "\n\n")
        let spoken = (paragraphs.first ?? text)
            .replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[*_#`]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let body = paragraphs.dropFirst().joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (spoken, body.isEmpty ? cleaned : body)
    }

    private static func complete(system: String, user: String, configuration: CompanionBrainConfiguration) async -> String? {
        let backend = OllamaCompanionBackend(endpoint: configuration.ollamaEndpoint)
        let started = Date()
        do {
            let text = try await backend.complete(model: configuration.textLocalModel, system: system, user: user)
            SpeechLogStore.shared.append(String(format: "Knowledge answer from %@ in %.1fs", configuration.textLocalModel, Date().timeIntervalSince(started)))
            return text.isEmpty ? nil : text
        } catch {
            SpeechLogStore.shared.append("Knowledge answer failed: \(error.localizedDescription)")
            return nil
        }
    }
}
