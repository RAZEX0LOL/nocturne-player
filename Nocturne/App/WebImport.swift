import AudioToolbox
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Имя и заголовки помогают начать загрузку. Формат для медиатеки определяем по самому файлу.
enum WebImport {
    private static let extensionsByMIME = ["audio/mpeg": "mp3", "audio/mp3": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a",
                                           "audio/m4a": "m4a", "audio/aac": "aac", "audio/flac": "flac", "audio/x-flac": "flac",
                                           "audio/wav": "wav", "audio/x-wav": "wav", "audio/wave": "wav", "audio/aiff": "aiff", "audio/x-aiff": "aiff"]

    static func canImport(_ response: URLResponse, preferredName: String? = nil, allowUnknownFile: Bool) -> Bool {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return false }
        let mime = response.mimeType?.lowercased() ?? ""
        if mime.hasPrefix("text/") || mime == "application/json" || mime == "application/xml" || mime.hasSuffix("+xml") { return false }
        if mime.hasPrefix("audio/") || audioExtension(for: fileName(for: response, preferredName: preferredName)) != nil { return true }
        return allowUnknownFile && ["", "application/octet-stream", "binary/octet-stream", "application/download", "application/force-download"].contains(mime)
    }

    static func fileName(for response: URLResponse, preferredName: String? = nil) -> String {
        // Имя из HTML download иногда есть только в WKDownload, а адрес может быть просто /file/42.
        let names = [preferredName, response.suggestedFilename, response.url?.lastPathComponent].compactMap { value -> String? in
            guard let value else { return nil }
            let name = (value.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
            guard !name.isEmpty, name != ".", name != "..", name != "/",
                  name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return name
        }
        let name = names.first(where: { audioExtension(for: $0) != nil }) ?? names.first ?? "track"
        let mime = response.mimeType?.lowercased() ?? ""
        if audioExtension(for: name) == nil,
           let ext = extensionsByMIME[mime] ?? UTType(mimeType: mime)?.preferredFilenameExtension,
           LocalLibrary.audioExtensions.contains(ext) {
            return (name as NSString).deletingPathExtension + "." + ext
        }
        return name
    }

    private static func detectedExtension(of url: URL) -> String? {
        // Сервер может назвать страницу входа песней, а настоящий WAV отдать как octet-stream.
        var opened: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &opened) == noErr, let opened else { return nil }
        defer { AudioFileClose(opened) }
        var type: AudioFileTypeID = 0
        var size = UInt32(MemoryLayout.size(ofValue: type))
        guard AudioFileGetProperty(opened, kAudioFilePropertyFileFormat, &size, &type) == noErr else { return nil }
        switch type {
        case kAudioFileWAVEType, kAudioFileRF64Type, kAudioFileBW64Type: return "wav"
        case kAudioFileAIFFType, kAudioFileAIFCType: return "aiff"
        case kAudioFileCAFType: return "caf"
        case kAudioFileMP3Type: return "mp3"
        case kAudioFileAAC_ADTSType: return "aac"
        case kAudioFileFLACType: return "flac"
        case kAudioFileM4BType: return "m4b"
        case kAudioFileM4AType, kAudioFileMPEG4Type: return "m4a"
        default: return nil
        }
    }

    private static func audioExtension(for name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        return LocalLibrary.audioExtensions.contains(ext) ? ext : nil
    }

    /// A fresh temporary folder for one download; removed after import.
    static func stagingFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("web-import-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    enum LinkError: LocalizedError {
        case notAudio, unreachable
        var errorDescription: String? {
            switch self {
            case .notAudio: String(localized: "Это не аудиофайл — пропущено")
            case .unreachable: String(localized: "Ссылка недоступна. Проверь сеть или открой исходную страницу.")
            }
        }
    }

    private static func metadata(_ url: URL, for seed: Song) async throws -> Song {
        let asset = AVURLAsset(url: url)
        guard !(try await asset.loadTracks(withMediaType: .audio)).isEmpty,
              (try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw LinkError.notAudio }
        var song = seed
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw LinkError.notAudio }
        song.duration = seconds
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            guard let text = try? await item.load(.stringValue), !text.isEmpty else { continue }
            switch item.commonKey {
            case .commonKeyTitle: song.title = text
            case .commonKeyArtist: song.artist = text
            case .commonKeyAlbumName: song.album = text
            default: break
            }
        }
        return song
    }

    @MainActor static func song(_ address: WebAudioAddress, title: String?, page: URL?) async throws -> Song {
        let library = LocalLibrary.shared
        var track = library.webTrack(address, title: title, page: page)
        if track.web?.confirmed == true { return track.song }
        let song: Song
        do {
            var request = URLRequest(url: address.url)
            request.setValue("bytes=0-63", forHTTPHeaderField: "Range")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw LinkError.unreachable }
            guard canImport(response, allowUnknownFile: true) else { throw LinkError.notAudio }
            song = try await metadata(address.url, for: track.song)
        }
        catch let error as LinkError { throw error }
        catch { throw LinkError.unreachable }
        try Task.checkCancellation()
        // Пока загружались теги, параллельное скачивание могло уже сохранить файл.
        track = library.webTrack(address, title: title, page: page)
        track.song = song
        track.web?.confirmed = true
        try library.writeWebTrack(track)
        return song
    }

    @MainActor static func begin(_ address: WebAudioAddress, title: String?, page: URL?, player: PlayerStore) throws -> Bool {
        let library = LocalLibrary.shared
        var track = library.webTrack(address, title: title, page: page)
        if library.url(for: address.id) != nil {
            player.show(String(localized: "Уже доступно без сети"))
            return false
        }
        if track.web?.transfer == .downloading {
            player.show(String(localized: "Загрузка уже идёт"))
            return false
        }
        track.web?.transfer = .downloading
        track.web?.attemptedAt = Date()
        try library.writeWebTrack(track)
        return true
    }

    @MainActor static func failed(_ id: String?) {
        guard let id, var track = LocalLibrary.shared.tracks[id], track.web?.transfer == .downloading else { return }
        track.web?.transfer = .failed
        try? LocalLibrary.shared.writeWebTrack(track)
    }

    static func transferFolder(_ address: WebAudioAddress) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("WebTransfers", isDirectory: true)
            .appendingPathComponent(String(address.id.dropFirst("local:web:".count)), isDirectory: true)
    }

    @MainActor static func download(_ address: WebAudioAddress, player: PlayerStore) {
        do { guard try begin(address, title: nil, page: nil, player: player) else { return } }
        catch { player.show(String(localized: "Загрузка не удалась")); return }
        player.show(String(localized: "Загрузка началась"))
        let folder = transferFolder(address).appendingPathComponent("direct", isDirectory: true)
        let model = BrowserModel.shared
        model.progressByTrack[address.id] = ResumableAudioTransfer.savedProgress(in: folder) ?? 0
        Task {
            defer { model.progressByTrack[address.id] = nil }
            do {
                let transfer = ResumableAudioTransfer(folder: folder, nameForResponse: { response in
                    canImport(response, allowUnknownFile: true) ? fileName(for: response) : nil
                }, progress: { fraction in
                    Task { @MainActor in
                        if model.progressByTrack[address.id] != nil { model.progressByTrack[address.id] = fraction }
                    }
                })
                let result = try await transfer.fetch(address.url)
                let staging = stagingFolder()
                defer { try? FileManager.default.removeItem(at: staging) }
                let file = staging.appendingPathComponent(result.name)
                try FileManager.default.linkItem(at: result.file, to: file)
                do { try await finish(file, id: address.id, player: player) }
                catch let error as LinkError {
                    try? FileManager.default.removeItem(at: folder)
                    throw error
                }
                try? FileManager.default.removeItem(at: folder)
            } catch {
                failed(address.id)
                let reason = (error as? URLError)?.code == .cannotDecodeContentData ? LinkError.notAudio : LinkError.unreachable
                player.show((error as? LinkError)?.localizedDescription ?? reason.localizedDescription)
            }
        }
    }

    @MainActor static func finish(_ file: URL, id: String?, player: PlayerStore) async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let detected = await Task.detached(priority: .userInitiated) { detectedExtension(of: file) }.value
        guard let detected else { throw LinkError.notAudio }
        let target = file.pathExtension.lowercased() == detected ? file : file.deletingPathExtension().appendingPathExtension(detected)
        if target != file { try FileManager.default.moveItem(at: file, to: target) }
        if let id {
            guard let track = LocalLibrary.shared.tracks[id] else { throw CancellationError() }
            var seed = track.song
            if track.web?.confirmed == false { seed.title = target.deletingPathExtension().lastPathComponent }
            seed.suffix = detected
            let song = try await metadata(target, for: seed)
            try LocalLibrary.shared.installWebCopy(target, for: id, metadata: song)
        } else {
            // Адрес blob существует только внутри страницы, для него сохраняем обычный локальный файл.
            if ["m4a", "m4b"].contains(detected) {
                guard (try await AVURLAsset(url: target).loadTracks(withMediaType: .video)).isEmpty else { throw LinkError.notAudio }
            }
            let result = await LocalLibrary.shared.importItems([target])
            if result.added == 0 { player.show(result.message); return }
        }
        player.show(String(localized: "Скачано на \(Device.name): \(target.deletingPathExtension().lastPathComponent)"))
    }
}

struct LinkImportView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    var media: BrowserModel.Media?
    var downloadInBrowser: (() -> Void)?
    @State private var address = ""
    @State private var operation: Task<Void, Never>?
    @State private var error: String?

    private var source: WebAudioAddress? { media?.address ?? WebAudioAddress(address) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let media {
                        Text(media.title).font(.headline)
                        Text(media.address.url.host ?? "").foregroundStyle(.secondary)
                    } else {
                        TextField("https://…", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("web.address")
                        PasteButton(payloadType: String.self) { strings in
                            if let text = strings.first { address = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                    }
                } footer: {
                    Text(String(localized: "Вставь ссылку на аудиофайл, чтобы слушать онлайн или сохранить музыку без сети."))
                }
                Section {
                    Button { play(queued: false) } label: { Label(String(localized: "Слушать"), systemImage: "play.fill") }
                        .accessibilityIdentifier("web.play")
                    Button { play(queued: true) } label: { Label(String(localized: "В очередь"), systemImage: "text.append") }
                        .accessibilityIdentifier("web.queue")
                    Button {
                        guard let source else { return }
                        if let downloadInBrowser { downloadInBrowser() } else { WebImport.download(source, player: player) }
                        dismiss()
                    } label: { Label(String(localized: "Скачать"), systemImage: "arrow.down.circle") }
                        .accessibilityIdentifier("web.download")
                }.disabled(source == nil || operation != nil)
                if operation != nil { ProgressView() }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(String(localized: "По ссылке")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Отмена")) { dismiss() } } }
        }
        .onDisappear { operation?.cancel() }
    }

    private func play(queued: Bool) {
        guard let source else { return }
        error = nil
        operation = Task {
            defer { operation = nil }
            do {
                let song = try await WebImport.song(source, title: media?.title, page: media?.page)
                try Task.checkCancellation()
                if queued { player.addToQueue([song], client: library.client, playWhenEmpty: false) }
                else { player.play([song], shuffle: false, client: library.client) }
                dismiss()
            } catch {
                if !Task.isCancelled {
                    self.error = media == nil ? error.localizedDescription
                        : String(localized: "Плеер не смог открыть ссылку. Нажми «Скачать», чтобы получить файл через открытую страницу.")
                }
            }
        }
    }
}

struct WebDownloadRow: View {
    let track: LocalLibrary.Track
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading) {
                Text(track.song.title).font(.body).lineLimit(2)
                Text(status).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if LocalLibrary.shared.url(for: track.song.id) != nil {
                Button { player.play([track.song], shuffle: false, client: library.client) } label: {
                    Image(systemName: "play.fill").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel(String(localized: "Слушать"))
            } else if track.web?.transfer == .downloading {
                if let progress = BrowserModel.shared.progressByTrack[track.song.id], progress > 0 {
                    Text(progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                } else { ProgressView() }
            } else if let source = track.web?.address {
                let browser = BrowserModel.shared
                let direct = WebImport.transferFolder(source).appendingPathComponent("direct")
                if let resume = browser.savedResume(source) {
                    Button(resumeLabel(resume.fraction)) { browser.resume(source, saved: resume, player: player) }
                } else if track.web?.page == nil || ResumableAudioTransfer.savedProgress(in: direct) != nil {
                    let fraction = ResumableAudioTransfer.savedProgress(in: direct)
                    Button(fraction.map(resumeLabel) ?? String(localized: "Повторить")) { WebImport.download(source, player: player) }
                }
                if let page = track.web?.page {
                    Button(String(localized: "Открыть страницу")) {
                        AddMusicCoordinator.shared.browserStart = page
                        AddMusicCoordinator.shared.request = .browser
                    }
                }
            }
        }.buttonStyle(.borderless)
    }

    private func resumeLabel(_ fraction: Double) -> String {
        if fraction <= 0 { return String(localized: "Продолжить загрузку") }
        let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "Продолжить с \(percent)")
    }

    private var status: String {
        if LocalLibrary.shared.url(for: track.song.id) != nil { return String(localized: "Доступно без сети") }
        if track.web?.transfer != .downloading, let source = track.web?.address,
           BrowserModel.shared.savedResume(source) != nil || ResumableAudioTransfer.savedProgress(in: WebImport.transferFolder(source).appendingPathComponent("direct")) != nil {
            return String(localized: "Загрузка приостановлена")
        }
        return track.web?.transfer == .downloading ? String(localized: "Скачивается") : String(localized: "Загрузка не удалась")
    }
}

/// In-app browser: the user goes wherever they like; responses that are audio files are saved to the library.
struct BrowserView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: BrowserModel
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                    TextField(String(localized: "Адрес или поиск"), text: $model.address)
                        .keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($editing)
                        .onSubmit { model.go() }
                        .onChange(of: editing) { _, value in model.isEditing = value }
                    if model.isLoading { ProgressView().controlSize(.small) }
                    if !model.address.isEmpty {
                        Button { model.address = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }
                            .accessibilityLabel(String(localized: "Очистить адрес"))
                    }
                }
                .padding(10).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius(12))).padding(.horizontal, 12).padding(.vertical, 8)
                WebView(webView: model.webView)
                if !model.downloads.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.downloads) { item in
                            HStack {
                                Image(systemName: "arrow.down.circle").foregroundStyle(Theme.accent)
                                Text(item.name).font(.caption).lineLimit(1)
                                Spacer()
                                ProgressView(value: item.progress).frame(width: 80)
                            }
                        }
                    }.padding(12).background(.ultraThinMaterial)
                }
            }
            .background(Theme.background)
            .navigationTitle(String(localized: "Браузер")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(String(localized: "Готово")) { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { model.webView.goBack() } label: { Image(systemName: "chevron.backward") }.disabled(!model.canGoBack)
                        .accessibilityLabel(String(localized: "Назад"))
                    Button { model.webView.goForward() } label: { Image(systemName: "chevron.forward") }.disabled(!model.canGoForward)
                        .accessibilityLabel(String(localized: "Вперёд"))
                    Spacer()
                    Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(String(localized: "Обновить"))
                }
            }
            .overlay(alignment: .top) { if let notice = player.notice { Toast(text: notice).padding(.top, 60) } }
            .animation(.spring(duration: 0.3), value: player.notice)
        }
        .onAppear {
            model.player = player
            if let start = AddMusicCoordinator.shared.browserStart { model.open(start); AddMusicCoordinator.shared.browserStart = nil }
            else if model.webView.url == nil { model.open(URL(string: "https://duckduckgo.com/")!) }
        }
        .sheet(item: Binding(get: { model.media }, set: { if $0 == nil { model.resolveMedia(.cancel) } })) { media in
            LinkImportView(media: media, downloadInBrowser: { model.resolveMedia(.download) })
        }
        .onDisappear { model.resolveMedia(.cancel); model.webView.pauseAllMediaPlayback(completionHandler: nil) }
    }
}

private struct WebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor @Observable
final class BrowserModel: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    static let shared = BrowserModel()
    var progressByTrack: [String: Double] = [:]
    struct Resume: Codable {
        let data: Data
        let filename: String
        let fraction: Double
    }
    private func browserFolder(_ address: WebAudioAddress) -> URL {
        WebImport.transferFolder(address).appendingPathComponent("browser", isDirectory: true)
    }
    func savedResume(_ address: WebAudioAddress) -> Resume? {
        guard let data = try? Data(contentsOf: browserFolder(address).appendingPathComponent("resume.json")),
              let saved = try? JSONDecoder().decode(Resume.self, from: data),
              (saved.filename as NSString).lastPathComponent == saved.filename,
              !saved.filename.isEmpty, saved.filename != ".", saved.filename != ".." else { return nil }
        return saved
    }
    func resume(_ address: WebAudioAddress, saved: Resume, player: PlayerStore) {
        do { guard try WebImport.begin(address, title: nil, page: nil, player: player) else { return } }
        catch { player.show(String(localized: "Загрузка не удалась")); return }
        self.player = player
        webView.resumeDownload(fromResumeData: saved.data) { [self] download in
            let folder = browserFolder(address)
            let file = folder.appendingPathComponent("payload", isDirectory: true).appendingPathComponent(saved.filename)
            register(download, file: file, trackID: address.id, checkpointable: true)
            progressByTrack[address.id] = saved.fraction
            download.delegate = self
        }
    }

    struct Item: Identifiable { let id: ObjectIdentifier; var name: String; var progress: Double }
    struct Media: Identifiable {
        let address: WebAudioAddress
        let title: String
        let page: URL?
        var id: String { address.id }
    }

    private(set) var media: Media?
    @ObservationIgnored private var mediaDecision: CheckedContinuation<WKNavigationResponsePolicy, Never>?
    @ObservationIgnored private var mainRequest: URL?
    func resolveMedia(_ policy: WKNavigationResponsePolicy) {
        let decision = mediaDecision
        mediaDecision = nil
        media = nil
        decision?.resume(returning: policy)
    }

    var address = ""
    /// While the user types, page loads must not overwrite the address field.
    @ObservationIgnored var isEditing = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var downloads: [Item] = []
    @ObservationIgnored private(set) lazy var webView: WKWebView = {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        return view
    }()
    @ObservationIgnored weak var player: PlayerStore?
    @ObservationIgnored private var active: [ObjectIdentifier: (download: WKDownload, file: URL, trackID: String?, checkpointable: Bool)] = [:]
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var originalScheduling: WKPreferences.InactiveSchedulingPolicy?

    /// Opens a typed address, or searches for the text.
    func go() {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if !text.contains(" "), text.contains("."), let url = URL(string: text.contains("://") ? text : "https://" + text) {
            load(url)
        } else if let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "https://duckduckgo.com/?q=\(query)") {
            load(url)
        }
    }

    func open(_ url: URL) { load(url) }
    private func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    private func refreshState() {
        canGoBack = webView.canGoBack; canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        if !isEditing, let url = webView.url?.absoluteString { address = url }
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { refreshState() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { refreshState() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { refreshState() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.targetFrame?.isMainFrame == true {
            mainRequest = navigationAction.request.httpMethod == "GET" ? navigationAction.request.url : nil
        }
        return navigationAction.shouldPerformDownload ? .download : .allow
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Ссылки с target="_blank" открываем в том же браузере, сохраняя сессию сайта.
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let response = navigationResponse.response
        let disposition = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let attachment = disposition.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "attachment"
        let unknownDownload = attachment || (navigationResponse.isForMainFrame && !navigationResponse.canShowMIMEType)
        if WebImport.canImport(response, allowUnknownFile: unknownDownload) {
            if navigationResponse.isForMainFrame, !attachment, let original = mainRequest,
               let address = WebAudioAddress(original.absoluteString) {
                resolveMedia(.cancel)
                return await withCheckedContinuation { decision in
                    mediaDecision = decision
                    media = Media(address: address, title: (WebImport.fileName(for: response) as NSString).deletingPathExtension, page: webView.url)
                }
            }
            return .download
        }
        if !navigationResponse.canShowMIMEType {
            if navigationResponse.isForMainFrame { player?.show(String(localized: "Nocturne Player сохраняет только аудиофайлы")) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        Log.library.notice("Browser: response became download")
        download.delegate = self
    }

    // MARK: Downloads

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard WebImport.canImport(response, preferredName: suggestedFilename, allowUnknownFile: true) else {
            player?.show(String(localized: "Nocturne Player сохраняет только аудиофайлы"))
            return nil
        }
        if let resumed = active[ObjectIdentifier(download)] { return resumed.file }
        let name = WebImport.fileName(for: response, preferredName: suggestedFilename)
        let original = download.originalRequest
        let source = original?.httpMethod == "GET" ? original?.url.flatMap { WebAudioAddress($0.absoluteString) } : nil
        if let source, let player {
            do { guard try WebImport.begin(source, title: (name as NSString).deletingPathExtension, page: webView.url, player: player) else { return nil } }
            catch { player.show(String(localized: "Загрузка не удалась")); return nil }
        }
        let folder: URL
        if let source {
            // Отдельная папка принадлежит только этой попытке. WebKit может ссылаться на
            // частичный файл после закрытия браузера и перезапуска приложения.
            var directory = browserFolder(source)
            try? FileManager.default.removeItem(at: directory)
            folder = directory.appendingPathComponent("payload", isDirectory: true)
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            catch { WebImport.failed(source.id); return nil }
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try? directory.setResourceValues(flags)
        } else { folder = WebImport.stagingFolder() }
        let file = folder.appendingPathComponent(name)
        let http = response as? HTTPURLResponse
        let supportsResume = http?.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes"
            && (http?.value(forHTTPHeaderField: "ETag") != nil || http?.value(forHTTPHeaderField: "Last-Modified") != nil)
        register(download, file: file, trackID: source?.id, checkpointable: supportsResume)
        return file
    }

    private func register(_ download: WKDownload, file: URL, trackID: String?, checkpointable: Bool) {
        let id = ObjectIdentifier(download)
        if active.isEmpty {
            let preferences = webView.configuration.preferences
            originalScheduling = preferences.inactiveSchedulingPolicy
            preferences.inactiveSchedulingPolicy = .throttle
        }
        active[id] = (download, file, trackID, checkpointable)
        if let trackID { progressByTrack[trackID] = 0 }
        downloads.append(Item(id: id, name: file.deletingPathExtension().lastPathComponent, progress: 0))
        trackProgress()
    }

    func downloadDidFinish(_ download: WKDownload) {
        Log.library.notice("Browser: download finished")
        guard let item = removeDownload(download) else { return }
        let player = player ?? .shared
        Task {
            defer {
                if let id = item.trackID, let address = LocalLibrary.shared.tracks[id]?.web?.address {
                    try? FileManager.default.removeItem(at: browserFolder(address))
                }
            }
            do { try await WebImport.finish(item.file, id: item.trackID, player: player) }
            catch {
                WebImport.failed(item.trackID)
                player.show((error as? WebImport.LinkError)?.localizedDescription ?? String(localized: "Загрузка не удалась"))
            }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        Log.library.error("Browser: download failed \(Log.describe(error), privacy: .public)")
        if let item = removeDownload(download) {
            storeResume(resumeData, item: item, fraction: download.progress.fractionCompleted)
            WebImport.failed(item.trackID)
            player?.show(String(localized: "Загрузка не удалась"))
        }
    }

    private func storeResume(_ data: Data?, item: (file: URL, trackID: String?), fraction: Double) {
        if let data, !data.isEmpty, let id = item.trackID, let address = LocalLibrary.shared.tracks[id]?.web?.address {
            let saved = Resume(data: data, filename: item.file.lastPathComponent, fraction: min(1, max(0, fraction)))
            do {
                try JSONEncoder().encode(saved).write(to: browserFolder(address).appendingPathComponent("resume.json"),
                                                     options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                return
            } catch {}
        }
        if let id = item.trackID, let address = LocalLibrary.shared.tracks[id]?.web?.address {
            try? FileManager.default.removeItem(at: browserFolder(address))
        } else { try? FileManager.default.removeItem(at: item.file.deletingLastPathComponent()) }
    }

    func checkpointBrowserDownloads() {
        let pending = active.values.filter { $0.trackID != nil && $0.checkpointable }
        guard !pending.isEmpty else { return }
        let background = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
        Task {
            defer { if background != .invalid { UIApplication.shared.endBackgroundTask(background) } }
            for item in pending {
                let fraction = item.download.progress.fractionCompleted
                let data = await item.download.cancel()
                guard let removed = removeDownload(item.download) else { continue }
                storeResume(data, item: removed, fraction: fraction)
                WebImport.failed(removed.trackID)
            }
        }
    }

    private func removeDownload(_ download: WKDownload) -> (file: URL, trackID: String?)? {
        let id = ObjectIdentifier(download)
        guard let item = active.removeValue(forKey: id) else { return nil }
        downloads.removeAll { $0.id == id }
        if let trackID = item.trackID { progressByTrack[trackID] = nil }
        if active.isEmpty, let originalScheduling {
            webView.configuration.preferences.inactiveSchedulingPolicy = originalScheduling
            self.originalScheduling = nil
        }
        return (item.file, item.trackID)
    }

    /// WKDownload reports progress through Progress; poll it while downloads run.
    private func trackProgress() {
        guard progressTask == nil else { return }
        progressTask = Task { [weak self] in
            while let self, !self.active.isEmpty {
                for index in self.downloads.indices {
                    if let item = self.active[self.downloads[index].id] {
                        let fraction = item.download.progress.fractionCompleted
                        self.downloads[index].progress = fraction
                        if let id = item.trackID { self.progressByTrack[id] = fraction }
                    }
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
            self?.progressTask = nil
        }
    }
}
