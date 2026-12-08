import SwiftUI

// Build 258: Menu › Documentation. Reads docs/TESLAR.md, shipped inside the app with every build, so what is shown
// always matches the build installed (works offline). Sections are the file's "## " headings, captions its "### ",
// tables become cards (first column the title, a short last column on the right).

struct DocSection: Identifiable {
    let id: Int
    let title: String
    var blocks: [DocBlock] = []
}

enum DocBlock {
    case caption(String)
    case text(String)
    case bullets([String])
    case table([[String]])   // rows without the header
}

enum DocFile {
    static let sections: [DocSection] = {
        guard let url = Bundle.main.url(forResource: "TESLAR", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }()

    static func parse(_ text: String) -> [DocSection] {
        var out: [DocSection] = []
        var para: [String] = [], bullets: [String] = [], rows: [[String]] = []
        func flush() {
            guard !out.isEmpty else { para = []; bullets = []; rows = []; return }
            if !para.isEmpty { out[out.count - 1].blocks.append(.text(para.joined(separator: " "))); para = [] }
            if !bullets.isEmpty { out[out.count - 1].blocks.append(.bullets(bullets)); bullets = [] }
            if rows.count > 1 {
                let numbered = rows[0].first == "#"   // a "#" column is dropped
                out[out.count - 1].blocks.append(.table(rows.dropFirst().map { numbered ? Array($0.dropFirst()) : $0 }))
            }
            rows = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush()
                out.append(DocSection(id: out.count, title: strip(String(line.dropFirst(3)))))
            } else if line.hasPrefix("### ") {
                flush()
                if !out.isEmpty { out[out.count - 1].blocks.append(.caption(strip(String(line.dropFirst(4))))) }
            } else if line.hasPrefix("|") {
                if !para.isEmpty || !bullets.isEmpty { let r = rows; rows = []; flush(); rows = r }
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }   // |---|---|
                rows.append(cells)
            } else if line.hasPrefix("- ") {
                if !para.isEmpty || !rows.isEmpty { flush() }
                bullets.append(String(line.dropFirst(2)))
            } else if line.isEmpty || line == "---" || line.hasPrefix("# ") || line.hasPrefix("**Current build") {
                flush()
            } else {
                if !bullets.isEmpty || !rows.isEmpty { flush() }
                para.append(line)
            }
        }
        flush()
        return out
    }

    /// "3.1 Tessie" -> "Tessie".
    private static func strip(_ s: String) -> String {
        s.replacingOccurrences(of: #"^[0-9.]+\s+"#, with: "", options: .regularExpression)
    }

    static func md(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    static func plain(_ s: String) -> String { s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "") }
}

// MARK: - Pages

struct DocumentationPage: View {
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    private var date: String { Bundle.main.object(forInfoDictionaryKey: "VTReleaseDate") as? String ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TCaption(text: "Teslar · Build \(build)" + (date.isEmpty ? "" : " · \(date)"))
                ForEach(DocFile.sections) { s in
                    NavigationLink { DocSectionPage(section: s) } label: {
                        MenuRow(title: s.title, subtitle: Self.subtitle(s.title), compact: true) { MenuSymbol(name: Self.icon(s.title), size: 18) }
                    }
                    .buttonStyle(.plain)
                }
                if DocFile.sections.isEmpty {
                    TFootnote(text: "The documentation isn't in this build.", color: TeslaDark.rowLabel)
                }
                Text("Shipped with the app, so it always matches the build installed. Works offline.")
                    .font(.app(size: 11)).foregroundStyle(TeslaDark.dim)
                    .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 30)
            }
        }
        .teslaPage("Documentation", black: true)
    }

    private static func icon(_ t: String) -> String {
        switch t {
        case "About Teslar": return "info.circle.fill"
        case "Connections": return "point.3.connected.trianglepath.dotted"
        case "Data fetched": return "arrow.down.to.line"
        case "Data on this iPhone": return "iphone"
        case "How figures are worked out": return "chart.bar.fill"
        case "Home Assistant package": return "house.fill"
        case "Building": return "hammer.fill"
        case "Build history": return "clock.fill"
        default: return "doc.text.fill"
        }
    }

    private static func subtitle(_ t: String) -> String? {
        switch t {
        case "About Teslar": return "Pages and menu"
        case "Connections": return "Services and where credentials are kept"
        case "Data fetched": return "What is read, and how often"
        case "Data on this iPhone": return "Files, sizes, backups"
        case "How figures are worked out": return "Bill, cost, efficiency, charge curve"
        case "Home Assistant package": return "volttime.yaml helpers and automations"
        case "Building": return "How the .ipa is made"
        case "Build history": return "What changed in each build"
        default: return nil
        }
    }
}

struct DocSectionPage: View {
    let section: DocSection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, b in block(b) }
                Color.clear.frame(height: 30)
            }
        }
        .teslaPage(section.title, black: true)
    }

    @ViewBuilder private func block(_ b: DocBlock) -> some View {
        switch b {
        case .caption(let t):
            TCaption(text: t)
        case .text(let t):
            Text(DocFile.md(t)).font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.top, 14)
        case .bullets(let list):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, t in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                        Text(DocFile.md(t)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.app(size: 13)).foregroundStyle(TeslaDark.rowLabel)
            .padding(.horizontal, 24).padding(.top, 14)
        case .table(let rows):
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    if i > 0 { Rectangle().fill(Color(white: 0.18)).frame(height: 1) }
                    card(r)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(white: 0.24), lineWidth: 1))
            .padding(.horizontal, 20).padding(.top, 8)
        }
    }

    /// A table row: the first column as the title, a short last column on the right, the rest below.
    private func card(_ r: [String]) -> some View {
        let cells = r
        let title = cells.first ?? ""
        let right = cells.count >= 3 && DocFile.plain(cells.last ?? "").count <= 24 ? cells.last : nil
        let lines = Array(cells.dropFirst().dropLast(right == nil ? 0 : 1))
        let status = section.title == "Connections" ? Self.connected(DocFile.plain(title)) : nil
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let status { Circle().fill(status ? TSurface.green : Color(white: 0.4)).frame(width: 6, height: 6) }
                Text(DocFile.md(title)).font(.app(size: 13.5, weight: .semibold)).foregroundStyle(.white)
                Spacer(minLength: 8)
                if let right { Text(DocFile.md(right)).font(.app(size: 12, weight: .medium)).foregroundStyle(TeslaDark.rowLabel) }
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, t in
                Text(DocFile.md(t)).font(.app(size: 11.5)).foregroundStyle(TeslaDark.rowLabel)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Whether a connection is set up on this phone (nil: nothing to set up).
    private static func connected(_ name: String) -> Bool? {
        if name.hasPrefix("Tessie") { return TessieClient.configured() != nil }
        if name.hasPrefix("Home Assistant") { return HAClient.configured() != nil }
        if name.hasPrefix("Tesla Fleet") { return TeslaFleet.signedIn }
        if name.hasPrefix("Open Charge Map") { return ChargerSearch.key != nil }
        return true
    }
}
