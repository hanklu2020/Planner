import SwiftUI
import PDFKit

enum Book: Hashable {
    case journal(String), contacts
    var name: String {
        switch self { case .journal(let year): return "Journal-\(year)"
        case .contacts: return "Contacts" }
    }
    // Supply XMP through Quartz so it owns the cross-reference table and metadata stream.
    private static let archiveMetadata = Data("""
    <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
      <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:pdfaid="http://www.aiim.org/pdfa/ns/id/">
          <pdfaid:part>2</pdfaid:part>
          <pdfaid:conformance>U</pdfaid:conformance>
        </rdf:Description>
      </rdf:RDF>
    </x:xmpmeta>
    <?xpacket end="w"?>
    """.utf8)

    func render(_ document: PlannerDocument) throws -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let accent = UIColor(red: 0.19, green: 0.39, blue: 0.32, alpha: 1)
        var failed = false
        let bytes = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.cgContext.addDocumentMetadata(Self.archiveMetadata as CFData)
            var y: CGFloat = 0
            var number = 0
            let compact = self != .contacts
            var photoBottom: CGFloat = 0
            var inset: CGFloat = 0
            func begin() {
                context.beginPage(); photoBottom = 0; y = compact ? 68:80; number += 1
                let style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: accent]
                ("PLANNER    /    " + name).draw(at: CGPoint(x: 54, y: 36), withAttributes: style)
                String(number).draw(at: CGPoint(x: 520, y: 790), withAttributes: style)
                accent.setFill(); UIRectFill(CGRect(x: 54, y: 59, width: 487, height: 0.6))
            }
            func text(_ body: String, size: CGFloat = 13, heading: Bool = false) {
                guard !body.isEmpty else { return }
                if y > (compact ? (heading ? 700 : 736) : (heading ? 665 : 729)) { begin() }
                let style = NSMutableParagraphStyle(); style.lineSpacing = compact ? 2 : 6
                let font = UIFont.systemFont(ofSize: size, weight: heading ? .semibold : .regular)
                let string = NSMutableAttributedString(string: body, attributes: [.paragraphStyle: style, .font: font, .foregroundColor: heading ? accent : UIColor.black])
                // Quartz leaves PingFang UI TC's contextual fullwidth comma out
                // of ToUnicode. Use a direct glyph mapping without changing the text.
                if let punctuation = UIFont(name: "HiraginoSans-W3", size: size) {
                    for (position, code) in body.utf16.enumerated() where code == 0xFF0C {
                        string.addAttributes([.font: punctuation, NSAttributedString.Key(kCTLanguageAttributeName as String): "ja"],
                                             range: NSRange(location: position, length: 1))
                    }
                }
                let setter = CTFramesetterCreateWithAttributedString(string)
                var start = 0
                while start < string.length {
                    if y > (compact ? 735 : 720) { begin() }
                    if photoBottom > y && photoBottom-y < 24 { y = photoBottom; continue }
                    let wrapping = y < photoBottom
                    let width = wrapping ? 487-inset : 487
                    let limit: CGFloat = wrapping ? photoBottom : 760
                    let box = CGRect(x: 54, y: 842-limit, width: width, height: limit-y)
                    let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), CGPath(rect: box, transform: nil), nil)
                    let count = CTFrameGetVisibleStringRange(frame).length
                    if count == 0 && wrapping { y = photoBottom; continue }
                    guard count > 0 else { failed = true; return }
                    let gc = context.cgContext
                    gc.saveGState(); gc.textMatrix = .identity
                    gc.translateBy(x: 0, y: 842); gc.scaleBy(x: 1, y: -1)
                    CTFrameDraw(frame, gc); gc.restoreGState()
                    let used = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: start, length: count), nil, CGSize(width: width, height: 100000), nil)
                    y += ceil(used.height) + (compact ? (heading ? 3 : 1) : 15)
                    start += count
                    if start < string.length { if wrapping { y = photoBottom } else { begin() } }
                }
            }
            begin()
            switch self {
            case .journal(let year):
                let entries = document.journal.filter { $0.calendarDay.hasPrefix(year + "-") }.sorted {
                    ($0.calendarDay, $0.date, $0.id.uuidString) < ($1.calendarDay, $1.date, $1.id.uuidString)
                }
                for entry in entries {
                    text(PlannerDates.text(entry.localDate, "M 月 d 日   EEEE"), size: 16, heading: true)
                    for (i, paragraph) in entry.paragraphs.enumerated() {
                        text(paragraph,size:12)
                        if let photos = entry.images, i < photos.count {
                            autoreleasepool {
                                guard let provider = CGDataProvider(data: photos[i].jpeg as CFData),
                                      let bitmap = CGImage(jpegDataProviderSource: provider, decode: nil,
                                                           shouldInterpolate: false, intent: .perceptual) else {
                                    failed = true; return
                                }
                                let image = UIImage(cgImage: bitmap)
                                y = max(y,photoBottom)
                                let factor = min(181 / image.size.width, 210 / image.size.height)
                                let w = image.size.width * factor, h = image.size.height * factor
                                if y+h > 760 { begin() }
                                let gc = context.cgContext
                                gc.saveGState()
                                gc.interpolationQuality = .none
                                gc.translateBy(x: 541-w, y: y+h)
                                gc.scaleBy(x: 1, y: -1)
                                gc.draw(bitmap, in: CGRect(x: 0, y: 0, width: w, height: h))
                                gc.restoreGState()
                                photoBottom = y+h+4; inset = w+10
                            }
                        }
                    }
                    y = max(y,photoBottom) + 8
                }
            case .contacts:
                text("人脈總冊", size: 24, heading: true)
                for p in document.contacts.sorted(by: { lhs, rhs in
                    if lhs.archived != rhs.archived { return !lhs.archived }
                    return (lhs.name, lhs.id.uuidString) < (rhs.name, rhs.id.uuidString)
                }) {
                    text(p.name + (p.archived ? "   ·   已封存" : ""), size: 18, heading: true)
                    let catalog = document.tagCatalog ?? ContactTagCatalog()
                    var labels = catalog.tags.filter { p.tagIDs?.contains($0.id) == true }.map { catalog.name(for: $0) }
                    if let birthday = p.birthday { labels.append("生日 " + birthday.title) }
                    text(labels.joined(separator: "    ·    "), size: 11)
                    text(p.details)
                    var events: [(Date, String)] = document.interactions.filter { $0.contactID == p.id }.map { ($0.date, $0.text) }
                    for r in document.completions where r.isVisible && r.contactIDs.contains(p.id) {
                        events.append((r.journalDate, r.title))
                    }
                    for (date, summary) in events.sorted(by: { $0.0 > $1.0 }) {
                        text(PlannerDates.text(date, "yyyy.MM.dd") + "     " + summary, size: 12)
                    }
                    y += 14
                }
            }
        }
        guard !failed, let pdf = PDFDocument(data: bytes), pdf.pageCount > 0 else { throw PlannerError.invalidBackup("無法排印完整內容。") }
        return bytes
    }
}

private struct PrintedBook: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.document = PDFDocument(url: url)
        return v
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

struct BookPreviewFile: Identifiable {
    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

@MainActor
final class BookPreview: ObservableObject {
    @Published var file: BookPreviewFile?
    @Published private(set) var busy = false
    private var temporaryFolder: URL?

    func open(_ book: Book, store: PlannerStore) {
        guard !busy, file == nil, temporaryFolder == nil else { return }
        busy = true
        let snapshot = store.data
        Task {
            defer { busy = false }
            do {
                let complete: PlannerDocument
                if case .journal(let year) = book { complete = try await store.cloud.complete(snapshot,year:year) }
                else { complete = snapshot }
                let url = try await Task.detached(priority: .userInitiated) {
                    let data = try book.render(complete)
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = folder.appendingPathComponent(book.name + ".pdf")
                    do { try data.write(to: url, options: [.atomic, .completeFileProtection]) }
                    catch { try? FileManager.default.removeItem(at: folder); throw error }
                    return url
                }.value
                temporaryFolder = url.deletingLastPathComponent()
                file = BookPreviewFile(url: url)
            } catch { store.error = error.localizedDescription }
        }
    }
    func cleanup() {
        if let temporaryFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
        temporaryFolder = nil
    }
}

struct BookPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let file: BookPreviewFile
    var body: some View {
        NavigationStack {
            PrintedBook(url: file.url)
                .navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { dismiss() }.accessibilityIdentifier("bookPreviewDone")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        ShareLink(item: file.url).accessibilityIdentifier("bookPreviewShare")
                    }
                }
        }
    }
}

struct BookButton: View {
    @EnvironmentObject private var store: PlannerStore
    @ObservedObject var preview: BookPreview
    var journal = false
    var body: some View {
        Group {
            if journal {
                Menu {
                    ForEach(Set(store.data.journal.map { String($0.calendarDay.prefix(4)) }).sorted(by: >), id: \.self) { year in
                        Button("\(year) 年日記 PDF") { preview.open(.journal(year), store: store) }
                    }
                } label: { Label("年度 PDF", systemImage: "book.pages") }
                .disabled(store.data.journal.isEmpty)
            } else {
                Button("人脈 PDF", systemImage: "book.pages") { preview.open(.contacts, store: store) }
            }
        }
        .accessibilityIdentifier(journal ? "journalBookButton" : "contactsBookButton")
        .disabled(preview.busy || preview.file != nil)
        .opacity(preview.busy ? 0.4 : 1)
        .overlay { if preview.busy { ProgressView().allowsHitTesting(false) } }
    }
}

