import SwiftUI
import UniformTypeIdentifiers

/// Ways to put music on the phone. Buttons anywhere set `request`; `AddMusicPresenter` on the root view shows the UI.
@MainActor @Observable
final class AddMusicCoordinator {
    static let shared = AddMusicCoordinator()
    enum Source: Identifiable { case files, folder, playlist, link, browser; var id: Self { self } }
    var request: Source?
    /// Page the browser opens first (debug hook `--open-browser <url>`).
    var browserStart: URL?
}

/// "+" menu for toolbars: files, a whole folder, a direct link or the built-in browser.
struct AddMusicMenu: View {
    var showsTitle = false
    var body: some View {
        Menu {
            Button { AddMusicCoordinator.shared.request = .files } label: { Label(String(localized: "Файлы с \(Device.name)"), systemImage: "doc.badge.plus") }
            Button { AddMusicCoordinator.shared.request = .folder } label: { Label(String(localized: "Папка целиком"), systemImage: "folder.badge.plus") }
            Button { AddMusicCoordinator.shared.request = .playlist } label: { Label(String(localized: "Импортировать плейлист с файлами"), systemImage: "music.note.list") }
            Divider()
            Button { AddMusicCoordinator.shared.request = .link } label: { Label(String(localized: "По ссылке"), systemImage: "link.badge.plus") }
            Button { AddMusicCoordinator.shared.request = .browser } label: { Label(String(localized: "Браузер"), systemImage: "safari") }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus").foregroundStyle(Theme.primary)
                if showsTitle { Text(String(localized: "Добавить музыку")); Spacer() }
            }.contentShape(Rectangle())
        }.accessibilityLabel(String(localized: "Добавить музыку"))
    }
}

struct AddMusicPresenter: ViewModifier {
    // Загрузка должна закончиться и после закрытия окна браузера.
    @State private var browser = BrowserModel.shared
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Bindable private var coordinator = AddMusicCoordinator.shared

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                browser.checkpointBrowserDownloads()
            }
            // One importer; iOS lets you pick folders only when the picker asks for folders alone.
            .fileImporter(isPresented: Binding(get: { coordinator.request == .files || coordinator.request == .folder || coordinator.request == .playlist },
                                               set: { if !$0 { coordinator.request = nil } }),
                          allowedContentTypes: coordinator.request == .folder ? [.folder] : coordinator.request == .playlist ? [.nocturnePlaylist] : [.audio],
                          allowsMultipleSelection: coordinator.request != .playlist) { result in
                coordinator.request = nil
                guard case .success(let urls) = result else { return }
                if let url = urls.first, url.pathExtension.lowercased() == PlaylistArchive.fileExtension {
                    Task { await importPortablePlaylist(url, library: library, player: player) }
                    return
                }
                Task {
                    let result = await LocalLibrary.shared.importItems(urls)
                    player.show(result.message)
                }
            }
            .sheet(isPresented: Binding(get: { coordinator.request == .link }, set: { if !$0 { coordinator.request = nil } })) {
                LinkImportView().appStores(library, player, downloads)
            }
            .fullScreenCover(isPresented: Binding(get: { coordinator.request == .browser }, set: { if !$0 { coordinator.request = nil } })) {
                BrowserView(model: browser).appStores(library, player, downloads)
            }
    }
}

extension View {
    func addMusicPresenter() -> some View { modifier(AddMusicPresenter()) }
}

extension UTType {
    static let nocturnePlaylist = UTType(exportedAs: "app.nocturne.playlist", conformingTo: .data)
}

@MainActor func importPortablePlaylist(_ url: URL, library: LibraryStore, player: PlayerStore) async {
    do {
        let name = try await LocalLibrary.shared.importPlaylist(url)
        if library.startMode == .welcome { library.useOnDevice() }
        player.show(String(localized: "Плейлист «\(name)» в медиатеке"))
    } catch { player.error = error.localizedDescription }
}

/// Экспортируем с диска в системные «Файлы», чтобы объём плейлиста не ограничивался памятью.
struct PlaylistExportPicker: UIViewControllerRepresentable {
    let source: URL
    let finish: () -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: () -> Void
        init(finish: @escaping () -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [source], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
