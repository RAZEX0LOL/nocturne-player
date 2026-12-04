import SwiftUI
import UniformTypeIdentifiers

/// Ways to put music on the phone. Buttons anywhere set `request`; `AddMusicPresenter` on the root view shows the UI.
@MainActor @Observable
final class AddMusicCoordinator {
    static let shared = AddMusicCoordinator()
    enum Source: Identifiable { case files, folder, link, browser; var id: Self { self } }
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
    @State private var browser = BrowserModel()
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Bindable private var coordinator = AddMusicCoordinator.shared

    func body(content: Content) -> some View {
        content
            // One importer; iOS lets you pick folders only when the picker asks for folders alone.
            .fileImporter(isPresented: Binding(get: { coordinator.request == .files || coordinator.request == .folder },
                                               set: { if !$0 { coordinator.request = nil } }),
                          allowedContentTypes: coordinator.request == .folder ? [.folder] : [.audio],
                          allowsMultipleSelection: true) { result in
                coordinator.request = nil
                guard case .success(let urls) = result else { return }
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
