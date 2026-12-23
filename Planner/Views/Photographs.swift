import SwiftUI
import PhotosUI
import ImageIO

enum Photographs {
    static func load(_ item: PhotosPickerItem, pixels: Int = 2048) async throws -> Data {
        guard let source = try await item.loadTransferable(type: Data.self) else { throw PlannerError.invalidBackup("無法讀取所選照片。") }
        return try await Task.detached {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
            guard let original = CGImageSourceCreateWithData(source as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(original, 0, options as CFDictionary),
                  let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.86) else {
                throw PlannerError.invalidBackup("照片格式無法讀取。")
            }
            return data
        }.value
    }
}

struct PortraitPicker: View {
    @EnvironmentObject private var store: PlannerStore
    @Binding var data: Data?
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var crop = false
    @State private var zoom = 1.0
    @State private var x = 0.0
    @State private var y = 0.0

    private func rect(_ image: UIImage, side: CGFloat) -> CGRect {
        let factor = side / min(image.size.width, image.size.height) * zoom
        let w = image.size.width * factor, h = image.size.height * factor
        return CGRect(x: (side-w)*(1+x)/2, y: (side-h)*(1+y)/2, width: w, height: h)
    }
    var body: some View {
        HStack {
            if let data, let thumb = UIImage(data: data) {
                Image(uiImage: thumb).resizable().frame(width: 52, height: 52).clipShape(Circle())
            }
            PhotosPicker(selection: $photo, matching: .images) { Label("選擇大頭照", systemImage: "person.crop.circle") }
            Spacer()
            if data != nil { Button("移除", role: .destructive) { data = nil } }
        }.buttonStyle(.borderless)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                defer { photo = nil }
                do {
                    image = UIImage(data: try await Photographs.load(item, pixels: 1536))
                    zoom = 1; x = 0; y = 0; crop = image != nil
                } catch { store.error = error.localizedDescription }
            }
        }
        .sheet(isPresented: $crop) {
            if let image {
                NavigationStack {
                    ScrollView {
                        let frame = rect(image, side: 240)
                        Image(uiImage: image).resizable().frame(width: frame.width, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY).frame(width: 240, height: 240, alignment: .topLeading).clipShape(Circle())
                        LabeledContent("縮放") { Slider(value: $zoom, in: 1...4) }
                        LabeledContent("左右") { Slider(value: $x, in: -1...1) }
                        LabeledContent("上下") { Slider(value: $y, in: -1...1) }
                    }.padding().navigationTitle("裁切大頭照").toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { crop = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("使用") {
                                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                                data = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format)
                                    .jpegData(withCompressionQuality: 0.85) { _ in image.draw(in: rect(image, side: 512)) }
                                crop = false
                            }
                        }
                    }
                }
            }
        }
    }
}

private final class InlinePhoto: NSTextAttachment {
    var original: JournalImage?
}

@MainActor final class Notebook: NSObject, ObservableObject, UITextViewDelegate {
    let view = UITextView()
    @Published var revision = 0
    @Published var selected: UUID?
    @Published var moving: UUID?
    var style: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle(); p.lineSpacing = 2; p.paragraphSpacing = 0
        return [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label, .paragraphStyle: p]
    }
    init(_ entry: JournalEntry) {
        super.init()
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityIdentifier = "journalText"
        view.backgroundColor = .clear; view.keyboardDismissMode = .interactive
        for (i, body) in entry.paragraphs.enumerated() {
            view.textStorage.append(NSAttributedString(string: body, attributes: style))
            if let images = entry.images, i < images.count { view.textStorage.append(attachment(images[i])) }
        }
        view.typingAttributes = style; view.delegate = self
        view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
    }
    private func attachment(_ value: JournalImage) -> NSAttributedString {
        let photo = InlinePhoto(); photo.original = value
        if let image = UIImage(data: value.jpeg) {
            let width = min(268, 300 * image.size.width / image.size.height)
            photo.image = image
            photo.bounds = CGRect(x: 0, y: 0, width: width, height: width * image.size.height / image.size.width)
        }
        let string = NSMutableAttributedString(attachment: photo)
        string.addAttributes(style, range:NSRange(location:0,length:1))
        return string
    }
    private var items: [(NSRange, JournalImage)] {
        var list: [(NSRange, JournalImage)] = []
        view.textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage.length)) { object, range, _ in
            if let image = (object as? InlinePhoto)?.original { list.append((range, image)) }
        }
        return list
    }
    func content(_ value: JournalEntry) -> JournalEntry {
        var entry = value
        let images = items.map { $0.1 }
        entry.text = view.textStorage.string
        entry.images = images.isEmpty ? nil : images
        return entry
    }
    func textViewDidChange(_ textView: UITextView) { revision += 1; textViewDidChangeSelection(textView) }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        !text.contains("\u{fffc}")
    }
    func textViewDidChangeSelection(_ textView: UITextView) {
        let cursor = textView.selectedRange.location
        selected = items.first { cursor == $0.0.location || cursor == NSMaxRange($0.0) }?.1.id
        if textView.markedTextRange == nil { textView.typingAttributes = style }
    }
    func insert(_ bytes: Data, at range: NSRange, replacing id: UUID?) {
        let target = id.flatMap { value in items.first { $0.1.id == value }?.0 } ?? range
        guard NSMaxRange(target) <= view.textStorage.length else { return }
        view.textStorage.replaceCharacters(in: target, with: attachment(JournalImage(jpeg: bytes)))
        finish(target.location + 1)
    }
    func moveHere() {
        guard let old = items.first(where: { $0.1.id == moving }) else { moving = nil; return }
        var cursor = view.selectedRange.location
        if cursor > old.0.location { cursor -= 1 }
        view.textStorage.deleteCharacters(in: old.0)
        view.textStorage.insert(attachment(old.1), at: cursor)
        finish(cursor+1)
    }
    private func finish(_ cursor: Int) {
        moving = nil
        view.selectedRange = NSRange(location: cursor, length: 0)
        view.scrollRangeToVisible(view.selectedRange)
        textViewDidChange(view)
    }
}

struct WritingPage: UIViewRepresentable {
    let book: Notebook
    func makeUIView(context: Context) -> UITextView { book.view }
    func updateUIView(_ view: UITextView, context: Context) {}
}

