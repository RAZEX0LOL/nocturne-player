import XCTest
import CryptoKit
import UIKit
import AVFoundation

final class NocturneUITests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor func testImportPortablePlaylistAndOpenExporter() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-library.startMode", "device", "-library.category", "Плейлисты", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        // Тот же образец читают Android, desktop и ядро Swift. Launch Services передаёт документ как в «Файлах».
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/cases/playlist-transfer/road.nocturneplaylist")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("nocturneplaylist")
        try FileManager.default.copyItem(at: fixture, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        app.open(copy)
        selectTab("Медиатека", in: app)
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Дорога")).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 12), app.debugDescription)
        playlist.tap()
        let rows = (0..<3).map { app.buttons["playlist.track." + String($0)] }
        XCTAssertTrue(rows[0].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(rows[0].label.contains("Morning"))
        XCTAssertTrue(rows[1].label.contains("Ночь"))
        XCTAssertTrue(rows[2].label.contains("Morning"))
        app.buttons["playlist.options"].tap()
        app.buttons["playlist.export"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Сохранить", "Save", "Переместить", "Move"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 12), app.debugDescription)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Экспорт локального плейлиста"; shot.lifetime = .keepAlways; add(shot)
        save.tap()
        let keepBoth = app.buttons.matching(NSPredicate(format: "label IN %@", ["Сохранить оба", "Оставить оба", "Keep Both"])).firstMatch
        if keepBoth.waitForExistence(timeout: 2) { keepBoth.tap() }
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(rows[0].exists)
    }
    #endif

    @MainActor private func openBrowserFixture(_ path: String, device: Bool = false) -> XCUIApplication {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let app = XCUIApplication()
        app.launchArguments = (device ? ["-library.startMode", "device"] : ["--demo"]) + ["--open-browser", server + path, "-AppleLanguages", "(ru)"]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20))
        let address = app.textFields.matching(NSPredicate(format: "value CONTAINS %@", path + "#ready")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 15))
        return app
    }

    @MainActor private func tapBrowserFixtureLink(_ row: Int, in app: XCUIApplication) {
        // WebKit иногда не публикует DOM в дереве XCTest. В тестовой странице ссылки занимают по 48 пунктов.
        app.webViews.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 65, dy: CGFloat(row * 48 + 24))).tap()
    }

    @MainActor func testBrowserOpensDownloadPageInNewTab() throws {
        let app = openBrowserFixture("/web-import-fixture")
        tapBrowserFixtureLink(0, in: app)
        let next = app.textFields.matching(NSPredicate(format: "value ENDSWITH 'page=files#ready'")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 6), "Не открылась страница загрузки в новой вкладке")
    }

    @MainActor func testBrowserDownloadsFromNewTabAndUsesAudioContent() throws {
        let app = openBrowserFixture("/web-import-fixture?page=files&run=" + UUID().uuidString.prefix(8).lowercased())
        func expectNotice(_ predicate: NSPredicate) {
            let notice = app.staticTexts.matching(predicate).firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 8), predicate.description)
        }
        tapBrowserFixtureLink(0, in: app)
        expectNotice(NSPredicate(format: "label BEGINSWITH 'Скачано на ' AND label CONTAINS 'Browser named'"))
        tapBrowserFixtureLink(1, in: app)
        expectNotice(NSPredicate(format: "label BEGINSWITH 'Скачано на ' AND label CONTAINS 'Browser attachment'"))
        tapBrowserFixtureLink(3, in: app)
        expectNotice(NSPredicate(format: "label CONTAINS 'Это не аудиофайл'"))
    }

    @MainActor func testBrowserContinuesDownloadAfterClosing() throws {
        let run = UUID().uuidString.prefix(8).lowercased()
        let title = "Browser background " + run
        let app = openBrowserFixture("/web-import-fixture?page=files&run=" + run, device: true)
        tapBrowserFixtureLink(2, in: app)
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Готово"].firstMatch.tap()
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Скачано на ' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 18), app.debugDescription)
        selectTab("Поиск", in: app)
        let field = app.descendants(matching: .any)["search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(run)
        let track = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", title)).firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: 14))
    }

    @MainActor func testBrowserResumesPartialDownloadAfterRelaunch() async throws {
        let run = UUID().uuidString.prefix(8).lowercased()
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let path = "/web-resume-fixture?run=" + run
        let app = openBrowserFixture(path, device: true)
        let link = app.webViews.links["Download audio"].firstMatch
        if link.waitForExistence(timeout: 3) { link.tap() }
        else { app.webViews.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 45, dy: 8)).tap() }
        let title = "Resume-" + run
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        try await Task.sleep(for: .seconds(2))
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        app.terminate()
        app.launchArguments = ["-library.startMode", "device", "-library.category", "Загрузки", "-AppleLanguages", "(ru)"]
        app.launch()
        selectTab("Медиатека", in: app)
        let resume = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Продолжить с ' OR label == 'Продолжить загрузку'")).firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8), app.debugDescription)
        resume.tap()
        let available = app.staticTexts["Доступно без сети"].firstMatch
        XCTAssertTrue(available.waitForExistence(timeout: 12), app.debugDescription)
        let (data, _) = try await URLSession.shared.data(from: URL(string: server + "/web-resume-status?run=" + run)!)
        let offsets = try JSONDecoder().decode([Int].self, from: data)
        XCTAssertTrue(offsets.contains(where: { $0 > 0 }), "Expected a ranged retry, found \(offsets)")
    }

    @MainActor private func makeDeviceTrackFolder(_ folderName: String, songs: [(String, String, Int)]) throws -> URL {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for (album, name, duration) in songs {
            let directory = folder.appendingPathComponent(album, isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(name + ".wav")
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1))
            let length = AVAudioFrameCount(22050 * duration)
            let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length))
            samples.frameLength = length
            let channel = try XCTUnwrap(samples.floatChannelData?[0])
            for i in 0..<Int(length) { channel[i] = 0.06 * sin(Float(i) * 0.09) }
            // Импорт сравнивает содержимое. Разные тестовые треки должны отличаться и байтами аудио.
            for (index, byte) in name.utf8.prefix(Int(length)).enumerated() { channel[index] = Float(byte) / 2048 }
            try AVAudioFile(forWriting: file, settings: format.settings).write(from: samples)
        }
        return folder
    }

    @MainActor private func setRecapDate(_ app: XCUIApplication, year: Int, month: Int, day: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 18)))
        app.launchEnvironment["NOCTURNE_TEST_RECAP_TIMESTAMP"] = String(date.timeIntervalSince1970)
        app.launchEnvironment["NOCTURNE_TEST_RECAP_SERVER"] = String(date.timeIntervalSince1970)
    }

    @MainActor func testYearRecapRejectsWrongClockAndOfflineFirstOpen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        try setRecapDate(app, year: 2026, month: 12, day: 15)
        // Настенные часы показывают декабрь, а сервер отвечает январём либо недоступен.
        for (value, expected) in [("1798761600", "Итоги откроются в декабре"), ("offline", "Подключись к интернету")] {
            app.launchEnvironment["NOCTURNE_TEST_RECAP_SERVER"] = value
            app.launch()
            let open = app.descendants(matching: .any)["recap.open"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 12))
            open.tap()
            XCTAssertTrue(app.staticTexts[expected].firstMatch.waitForExistence(timeout: 6), app.debugDescription)
            XCTAssertFalse(app.buttons["recap.year"].exists)
            if value == "offline" {
                app.buttons["recap.retry"].tap()
                XCTAssertTrue(app.buttons["recap.retry"].waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    @MainActor func testYearRecapLocksOpenScreenAtTrustedMidnight() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        try setRecapDate(app, year: 2026, month: 12, day: 15)
        app.launchEnvironment["NOCTURNE_TEST_RECAP_SERVER"] = String(1_798_761_600 - 9)
        app.launch()
        let open = app.descendants(matching: .any)["recap.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        open.tap()
        let year = app.buttons["recap.year"]
        XCTAssertTrue(year.waitForExistence(timeout: 6))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: year)], timeout: 15), .completed)
    }

    @MainActor func testYearRecapLiveTimeWhenRequested() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NOCTURNE_LIVE_RECAP_TIME"] == "1", "Требует доступа к опубликованному сайту")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        try setRecapDate(app, year: 2026, month: 12, day: 15)
        app.launchEnvironment.removeValue(forKey: "NOCTURNE_TEST_RECAP_SERVER")
        let (_, response) = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "https://nocturne.razex.online/recap-time?v=\(UUID().uuidString)")))
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 204)
        let header = try XCTUnwrap(http.value(forHTTPHeaderField: "Date"))
        app.launch()
        let open = app.descendants(matching: .any)["recap.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        open.tap()
        if header.contains(" Dec ") {
            XCTAssertTrue(app.buttons["recap.year"].waitForExistence(timeout: 12), app.debugDescription)
        } else {
            XCTAssertTrue(app.staticTexts["Итоги откроются в декабре"].firstMatch.waitForExistence(timeout: 12), app.debugDescription)
        }
    }

    @MainActor func testYearRecapEntryPointsRespectUTCSeason() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        for (year, month, day, visible) in [(2026, 11, 30, false), (2026, 12, 31, true), (2027, 1, 1, false)] {
            try setRecapDate(app, year: year, month: month, day: day)
            app.launch()
            let gear = app.buttons["Настройки"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 12))
            let recap = app.descendants(matching: .any)["recap.open"].firstMatch
            XCTAssertEqual(recap.exists, visible, "Home: \(year)-\(month)-\(day)")
            _ = openListeningStatistics(in: app)
            XCTAssertEqual(recap.exists, visible, "Statistics: \(year)-\(month)-\(day)")
            if visible {
                recap.tap()
                XCTAssertTrue(app.buttons["recap.year"].waitForExistence(timeout: 8))
            }
            app.terminate()
        }
    }

    @MainActor private func attachRecap(_ name: String, from app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Year recap • " + name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor func testYearRecapImportsPlaysSavesAndShares() throws {
        let app = XCUIApplication()
        try setRecapDate(app, year: 2026, month: 12, day: 31)
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let route = server + "/recap-apple-" + UUID().uuidString
        app.launchArguments = ["--connect", route, "test", "demo", "-library.category", "Плейлисты", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let open = app.descendants(matching: .any)["recap.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
        attachRecap("entry", from: app)
        open.tap()
        let importButton = app.buttons["recap.server"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 8), app.debugDescription)
        if app.staticTexts["Пока нет прослушиваний"].exists {
            attachRecap("empty", from: app)
        }
        importButton.tap()
        let imported = NSPredicate(format: "label == %@ AND enabled == true", "Обновить историю Navidrome")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: imported, object: importButton)], timeout: 20), .completed, app.debugDescription)
        let play = app.buttons["recap.playTop"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["recap.share"].isHittable)
        attachRecap("track", from: app)
        play.tap()
        let pages = app.segmentedControls["recap.pages"]
        app.buttons["recap.next"].tap()
        let peak = app.descendants(matching: .any)["recap.peak"].firstMatch
        XCTAssertTrue(peak.waitForExistence(timeout: 8), app.debugDescription)
        attachRecap("months", from: app)
        pages.buttons["Плейлист"].tap()
        let save = app.buttons["recap.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(save.isHittable, app.debugDescription)
        save.coordinate(withNormalizedOffset: .init(dx: 0.55, dy: 0.5)).press(forDuration: 0.12)
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Сохранено'"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 8), .completed, app.debugDescription)
        attachRecap("saved playlist", from: app)
        app.buttons["recap.share"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5) || app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Copy' OR label CONTAINS[c] 'Скопировать'")).firstMatch.exists, app.debugDescription)
        app.terminate()
        app.launch()
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
        open.tap()
        XCTAssertTrue(app.buttons["recap.playTop"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: imported, object: app.buttons["recap.server"])], timeout: 10), .completed, app.debugDescription)
        app.terminate()
        try setRecapDate(app, year: 2027, month: 1, day: 1)
        app.launch()
        selectTab("Медиатека", in: app)
        let digest = SHA256.hash(data: Data(("test@" + route).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let myPlaylist = app.buttons["library.playlist.device-playlist-year-2026-" + digest]
        XCTAssertTrue(myPlaylist.waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
        app.launchArguments = ["--connect", route, "another-user", "demo", "-library.category", "Плейлисты", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        selectTab("Медиатека", in: app)
        XCTAssertFalse(myPlaylist.exists, app.debugDescription)
    }

    @MainActor func testYearRecapRecordsOnDevicePlayback() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        let app = XCUIApplication()
        try setRecapDate(app, year: Calendar(identifier: .gregorian).component(.year, from: .now), month: 12, day: 31)
        let title = "Recap " + UUID().uuidString.prefix(6)
        let folder = try makeDeviceTrackFolder(title, songs: [("", title, 34)])
        app.launchArguments = ["-library.startMode", "device", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        XCTAssertTrue(app.buttons["Настройки"].firstMatch.waitForExistence(timeout: 12))
        app.open(folder.appendingPathComponent(title + ".wav"))
        selectTab("Поиск", in: app)
        let field = app.descendants(matching: .any)["search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(title + "\n")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12), app.debugDescription)
        row.tap()
        // Нужен реальный интервал работы плеера, включая сохранение засчитанного локального прослушивания.
        try await Task.sleep(for: .seconds(21))
        selectTab("Обзор", in: app)
        let open = app.descendants(matching: .any)["recap.open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
        open.tap()
        let playlist = app.segmentedControls["recap.pages"].buttons["Плейлист"]
        XCTAssertTrue(playlist.waitForExistence(timeout: 8), app.debugDescription)
        playlist.tap()
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 6), app.debugDescription)
        app.buttons["recap.save"].tap()
        XCTAssertEqual(app.buttons["recap.save"].label, "Сохранено")
        XCTAssertFalse(app.buttons["recap.server"].exists)
    }

    @MainActor private func openDeviceTrackLibrary() throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Медиатека iPhone")
        let folder = try makeDeviceTrackFolder("Nocturne Queue Fixture", songs: [
            ("A Side", "Morning Fog", 21), ("A Side", "River Lights", 12), ("B Side", "Night Garden", 43)
        ])

        let app = XCUIApplication()
        app.launchArguments = ["-library.startMode", "device", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        app.open(folder)
        selectTab("Медиатека", in: app)
        return app
    }

    @MainActor private func revealDeviceControl(_ element: XCUIElement, in app: XCUIApplication, scrollingDown: Bool) {
        // На симуляторе могут остаться другие импорты; LazyVStack создаёт строки по мере прокрутки.
        for _ in 0..<18 {
            if element.exists && element.isHittable { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: scrollingDown ? 0.70 : 0.36))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: scrollingDown ? 0.38 : 0.72))
            from.press(forDuration: 0.03, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0)
        }
        XCTFail("Не удалось прокрутить к " + element.description)
    }

    @MainActor private func deviceRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'device.track.' AND label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor func testLocalOverviewFromFirstImportToRestoredQueue() throws {
        try XCTSkipUnless([UIUserInterfaceIdiom.phone, .pad].contains(UIDevice.current.userInterfaceIdiom))
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let originalOrientation = XCUIDevice.shared.orientation
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if isPad { XCUIDevice.shared.orientation = originalOrientation } }
        let titles = ["Amber", "Blue", "Coral", "Dusk"].map { "Overview " + $0 }
        let folder = try makeDeviceTrackFolder("Overview Tracks", songs: titles.enumerated().map { ("Overview", $0.element, 60 + $0.offset) })
        let app = XCUIApplication()
        app.launchArguments = ["-library.startMode", "device", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        func checkOverviewSelected() {
            let mobileTab = app.tabBars.buttons["Обзор"].firstMatch
            let tab = mobileTab.exists ? mobileTab : app.buttons["Обзор"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 12))
            XCTAssertTrue(tab.isSelected)
        }
        checkOverviewSelected()
        let addMusic = app.buttons["home.device.add"]
        let start = app.buttons["home.device.start"]
        let title = app.staticTexts["home.device.title"]
        let toggle = app.buttons["home.device.toggle"]
        let elapsed = app.staticTexts["home.device.elapsed"]
        let preview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home.device.next.'"))
        let libraryPicker = app.segmentedControls["device.library-view"]

        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func tapCardButton(_ button: XCUIElement) {
            let frame = button.frame
            // Системный hit point SwiftUI Label может отличаться от видимой области текста после восстановления.
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.minX + frame.width * 0.65, dy: frame.midY)).press(forDuration: 0.15)
        }
        XCTAssertFalse(libraryPicker.exists)
        let wasEmpty = addMusic.exists
        if wasEmpty {
            capture("Local overview - empty")
            addMusic.press(forDuration: 0.15)
            XCTAssertTrue(app.buttons["Папка целиком"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["По ссылке"].exists)
            // Закрываем системное меню перед передачей файлов из другого приложения.
            app.coordinate(withNormalizedOffset: .init(dx: 0.1, dy: 0.9)).tap()
        } else {
            XCTAssertTrue(start.exists || title.exists, app.debugDescription)
        }
        app.open(folder)
        if wasEmpty {
            XCTAssertTrue(start.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertFalse(toggle.exists)
            XCTAssertFalse(elapsed.exists)
            capture("Local overview - first import")
            tapCardButton(start)
        } else {
            // При запуске в составе всего набора у приложения может остаться очередь от другого теста.
            selectTab("Медиатека", in: app)
            libraryPicker.buttons["Треки"].tap()
            let row = deviceRow(titles[0], in: app)
            revealDeviceControl(row, in: app, scrollingDown: true)
            row.tap()
            selectTab("Обзор", in: app)
        }
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        let first = title.label
        XCTAssertTrue(titles.contains(first), first)
        let advancing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != '0:00'"), object: elapsed)
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(elapsed.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 10), .completed, "Время воспроизведения должно увеличиваться")
        tapCardButton(toggle)
        let isPaused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Продолжить'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [isPaused], timeout: 5), .completed)
        let savedPosition = elapsed.label
        XCTAssertNotEqual(savedPosition, "0:00")
        XCTAssertEqual(preview.count, 2)
        let nextID = preview.element(boundBy: 0).identifier
        let nextTitle = try XCTUnwrap(titles.first { preview.element(boundBy: 0).label.contains($0) })
        let shown = [preview.element(boundBy: 0).label, preview.element(boundBy: 1).label]
        let hiddenTitle = try XCTUnwrap(titles.first { candidate in
            candidate != first && !shown.contains(where: { $0.contains(candidate) })
        })
        capture("Local overview - resume and queue")
        app.buttons["home.device.queue"].press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["queue.close"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", hiddenTitle)).firstMatch.exists)
        app.buttons["queue.close"].tap()
        selectTab("Медиатека", in: app)
        XCTAssertTrue(libraryPicker.waitForExistence(timeout: 8))
        libraryPicker.buttons["Треки"].tap()
        XCTAssertTrue(deviceRow(first, in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(toggle.exists)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
        app.terminate()
        app.launch()
        checkOverviewSelected()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, first)
        let restoredPosition = elapsed.label
        XCTAssertEqual(restoredPosition, savedPosition)
        XCTAssertEqual(preview.element(boundBy: 0).identifier, nextID)
        tapCardButton(toggle)
        let isPlaying = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Пауза'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [isPlaying], timeout: 5), .completed, app.debugDescription)
        let resumed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", restoredPosition), object: elapsed)
        XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 10), .completed)
        app.buttons[nextID].press(forDuration: 0.15)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", nextTitle), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 8), .completed)
    }

    @MainActor func testDeviceTracksContinueAcrossSourceFolders() throws {
        let app = try openDeviceTrackLibrary()
        let tracks = app.segmentedControls["device.library-view"].buttons["Треки"]
        XCTAssertTrue(tracks.waitForExistence(timeout: 12))
        XCTAssertTrue(tracks.isSelected)
        let first = "Morning Fog", middle = "River Lights", last = "Night Garden"
        let one = deviceRow(first, in: app), two = deviceRow(middle, in: app), three = deviceRow(last, in: app)
        let shuffleAll = app.buttons["Перемешать"].firstMatch
        revealDeviceControl(three, in: app, scrollingDown: true)
        XCTAssertLessThan(one.frame.midY, two.frame.midY)
        XCTAssertLessThan(two.frame.midY, three.frame.midY)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "iPhone on-device track list"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        // Предыдущий режим перемешивания не должен менять порядок после нажатия на строку.
        revealDeviceControl(shuffleAll, in: app, scrollingDown: false)
        shuffleAll.tap()
        revealDeviceControl(two, in: app, scrollingDown: true)
        two.tap()
        let mini = app.buttons["player.open"].firstMatch
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", middle), object: mini)
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 8), .completed)
        let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", last), object: mini)
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 28), .completed)
        let shuffle = app.buttons["player.shuffle"]
        for _ in 0..<2 where !shuffle.exists {
            mini.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5)).press(forDuration: 0.15)
            _ = shuffle.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(shuffle.exists, app.debugDescription)
        XCTAssertFalse(shuffle.isSelected)
    }

    @MainActor func testManualDeviceAlbumsSelectTracksAndPersist() throws {
        let app = try openDeviceTrackLibrary()
        let picker = app.segmentedControls["device.library-view"]
        let tracks = picker.buttons["Треки"], albums = picker.buttons["Альбомы"]
        XCTAssertTrue(albums.waitForExistence(timeout: 12))
        albums.tap()
        let create = app.buttons["device.create-album"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))

        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        func card(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'device.album.' AND label CONTAINS %@", name)).firstMatch
        }
        for folder in ["A Side", "B Side"] { XCTAssertFalse(card(folder).exists) }
        let existing = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'device.album.'"))
        if existing.count == 0 {
            XCTAssertTrue(app.descendants(matching: .any)["device.albums-empty"].firstMatch.exists)
            capture("Empty manual albums")
        }

        let nameField = app.textFields["device.album-name"]
        let save = app.buttons["device.album-save"]
        let chooseAll = app.descendants(matching: .any)["device.album-select-all"].firstMatch
        func openCreator() {
            for _ in 0..<2 where !nameField.exists {
                revealDeviceControl(create, in: app, scrollingDown: false)
                create.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.5)).press(forDuration: 0.15)
                _ = nameField.waitForExistence(timeout: 5)
            }
            XCTAssertTrue(nameField.exists, app.debugDescription)
        }
        func choice(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'device.album-choice.' AND label CONTAINS %@", name)).firstMatch
        }
        let firstTitle = "Morning Fog", middleTitle = "River Lights", lastTitle = "Night Garden"
        let first = choice(firstTitle), middle = choice(middleTitle), last = choice(lastTitle)
        let subsetName = card("Night Drive").exists ? "Night Drive " + UUID().uuidString.prefix(6) : "Night Drive"
        let allName = card("Whole Collection").exists ? "Whole Collection " + UUID().uuidString.prefix(6) : "Whole Collection"
        openCreator()
        XCTAssertFalse(save.isEnabled)
        first.tap()
        last.tap()
        XCTAssertFalse(save.isEnabled)
        nameField.tap(); nameField.typeText(subsetName)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let subset = card(subsetName)
        XCTAssertTrue(subset.waitForExistence(timeout: 10))
        subset.tap()
        let subsetFirst = deviceRow(firstTitle, in: app), subsetLast = deviceRow(lastTitle, in: app)
        XCTAssertTrue(subsetLast.waitForExistence(timeout: 8))
        XCTAssertTrue(subsetFirst.exists)
        XCTAssertFalse(deviceRow(middleTitle, in: app).exists)
        app.buttons["Слушать"].firstMatch.tap()
        let mini = app.buttons["player.open"].firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", firstTitle), object: mini)], timeout: 8), .completed)
        app.buttons["Следующий трек"].firstMatch.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", lastTitle), object: mini)], timeout: 8), .completed)

        app.terminate()
        app.launch()
        selectTab("Медиатека", in: app)
        XCTAssertTrue(subset.waitForExistence(timeout: 10))
        XCTAssertTrue(albums.isSelected)
        openCreator()
        XCTAssertTrue(chooseAll.waitForExistence(timeout: 8), app.debugDescription)
        nameField.tap(); nameField.typeText(allName + "\n")
        XCTAssertFalse(save.isEnabled)
        chooseAll.tap()
        XCTAssertTrue(first.isSelected && middle.isSelected && last.isSelected)
        capture("Device album track selection")
        XCTAssertTrue(save.isEnabled)
        chooseAll.tap()
        XCTAssertFalse(first.isSelected || middle.isSelected || last.isSelected)
        XCTAssertFalse(save.isEnabled)
        chooseAll.tap()
        save.tap()
        let complete = card(allName)
        XCTAssertTrue(complete.waitForExistence(timeout: 10))
        XCTAssertTrue(subset.exists)
        capture("User-created device albums")
        complete.tap()
        XCTAssertTrue(deviceRow(firstTitle, in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(deviceRow(middleTitle, in: app).exists)
        XCTAssertTrue(deviceRow(lastTitle, in: app).exists)
        // Одна песня есть в обоих альбомах. Обложка плеера должна вести в тот, из которого её запустили.
        deviceRow(firstTitle, in: app).tap()
        let sleeve = app.buttons["player.openArtworkAlbum"]
        for _ in 0..<2 where !sleeve.exists {
            mini.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5)).press(forDuration: 0.15)
            _ = sleeve.waitForExistence(timeout: 4)
        }
        XCTAssertEqual(sleeve.value as? String, allName)
        app.buttons["Свернуть плеер"].tap()
        app.terminate()
        app.launch()
        selectTab("Поиск", in: app)
        let search = app.descendants(matching: .any)["search.field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap(); search.typeText(allName)
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.device-album.' AND label == %@", allName)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        result.tap()
        XCTAssertTrue(deviceRow(middleTitle, in: app).waitForExistence(timeout: 8))
        selectTab("Медиатека", in: app)
        XCTAssertTrue(card(allName).waitForExistence(timeout: 8))
        tracks.tap()
        XCTAssertTrue(deviceRow(firstTitle, in: app).waitForExistence(timeout: 8))
    }

    @MainActor func testSettingsDirectoryAndDetailScreens() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Настройки iPhone")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let settings = app.buttons["Настройки"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let sections = app.buttons["settings.sections"]
        XCTAssertTrue(sections.waitForExistence(timeout: 10))

        func capture(_ name: String) {
            let picture = XCTAttachment(screenshot: app.screenshot())
            picture.name = name
            picture.lifetime = .keepAlways
            add(picture)
        }
        func back() {
            let button = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.tap()
        }
        func open(_ name: String) {
            XCTAssertTrue(sections.waitForExistence(timeout: 10))
            sections.tap()
            let entry = app.buttons[name].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 8))
            entry.tap()
        }
        capture("Settings directory")
        let search = app.descendants(matching: .any)["settings.search"].firstMatch
        search.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        app.typeText("ReplayGain\n")
        let sound = app.buttons["settings.group.Звук"]
        XCTAssertTrue(sound.waitForExistence(timeout: 10))
        sound.tap()
        let equalizer = app.buttons["settings.equalizer"]
        XCTAssertTrue(equalizer.waitForExistence(timeout: 8))
        equalizer.tap()
        let enable = app.switches["eq.enabled"]
        XCTAssertTrue(enable.waitForExistence(timeout: 8))
        let preset = app.buttons["eq.preset"].firstMatch
        XCTAssertTrue(preset.waitForExistence(timeout: 8))
        func selectPreset(_ name: String) {
            let option = app.buttons[name].firstMatch
            for _ in 0..<2 where !option.exists {
                preset.tap()
                _ = option.waitForExistence(timeout: 4)
            }
            XCTAssertTrue(option.exists, app.debugDescription)
            option.tap()
            XCTAssertTrue(option.waitForNonExistence(timeout: 8))
        }
        selectPreset("Больше баса")
        let band = app.sliders["eq.band.0"]
        XCTAssertTrue(band.waitForExistence(timeout: 8))
        band.adjust(toNormalizedSliderPosition: 0.25)
        let changed = try XCTUnwrap(band.value as? String)
        selectPreset("Ровно")
        XCTAssertNotEqual(band.value as? String, changed)
        selectPreset("Свой")
        XCTAssertEqual(band.value as? String, changed)
        capture("Equalizer bands")
        back()
        back()
        search.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5)).tap()
        let clear = search.buttons.firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 8))
        clear.tap()
        app.typeText("\n")
        for (group, item, photo) in [("Качество потока", "Wi-Fi", "Streaming quality"), ("Загрузки", "Готовить очередь для офлайна", "Downloads"),
                                     ("Текст песни", "Текст песни по центру", "Lyrics"), ("Хранилище", "Очистить кэш обложек", "Storage"),
                                     ("О приложении", "settings.language", "About"), ("Серверы", "settings.connect-server", "Servers")] {
            open(group)
            XCTAssertTrue(app.descendants(matching: .any)[item].firstMatch.waitForExistence(timeout: 8), group)
            capture(photo)
            if group == "Серверы" {
                app.buttons[item].firstMatch.tap()
                XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 8))
                capture("Server connection")
                app.buttons["Закрыть"].firstMatch.tap()
            }
            back()
        }
    }

    @MainActor private func openListeningStatistics(in app: XCUIApplication) -> XCUIElement {
        let gear = app.buttons["Настройки"].firstMatch
        let stats = app.buttons["settings.stats"]
        XCTAssertTrue(gear.waitForExistence(timeout: 12))
        for _ in 0..<2 where !stats.exists {
            gear.tap()
            _ = stats.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(stats.exists)
        let period = app.descendants(matching: .any)["stats.period"].firstMatch
        for _ in 0..<2 where !period.exists && stats.exists {
            stats.tap()
            _ = period.waitForExistence(timeout: 6)
        }
        XCTAssertTrue(period.exists, app.debugDescription)
        return period
    }

    @MainActor func testListeningStatisticsPeriods() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Статистика iPhone")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let period = openListeningStatistics(in: app)
        for (name, image) in [("Неделя", "Listening statistics"), ("Месяц", "Listening statistics month"), ("Всё время", "Listening statistics all time")] {
            period.tap()
            let option = app.buttons[name].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 6))
            option.tap()
            XCTAssertTrue(option.waitForNonExistence(timeout: 6))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = image
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    @MainActor func testAlbumArtworkAndPlayerPullDown() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Жесты плеера на телефоне")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-appearance.coverSwipe", "YES"]
        app.launch()
        let feature = app.buttons["home.artwork"]
        XCTAssertTrue(feature.waitForExistence(timeout: 15))
        let album = try XCTUnwrap(feature.value as? String)
        feature.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.22)).tap()
        let listen = app.buttons["Слушать"].firstMatch
        XCTAssertTrue(listen.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Перемешать"].isHittable)
        listen.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        let sleeve = app.buttons["player.openArtworkAlbum"]
        XCTAssertTrue(sleeve.waitForExistence(timeout: 8))
        XCTAssertEqual(sleeve.value as? String, album)
        let toggle = app.buttons["player.toggle"]
        if toggle.label == "Пауза" { toggle.tap() }
        let title = app.staticTexts["player.title"]
        let originalTrack = title.label
        let left = sleeve.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5))
        let right = sleeve.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5))
        right.press(forDuration: 0.1, thenDragTo: left)
        expectation(for: NSPredicate(format: "label != %@", originalTrack), evaluatedWith: title)
        waitForExpectations(timeout: 8)
        let nextTrack = title.label
        let close = app.buttons["Свернуть плеер"]
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: window.frame.width * 0.5, dy: close.frame.midY - window.frame.minY))
        start.press(forDuration: 0.12, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 150)))
        XCTAssertTrue(sleeve.waitForNonExistence(timeout: 8))
        XCTAssertTrue(mini.isHittable)
        mini.tap()
        XCTAssertTrue(sleeve.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, nextTrack)
        app.buttons["player.cover"].tap()
        XCTAssertTrue(app.buttons["player.cover"].isSelected)
        sleeve.tap()
        XCTAssertTrue(sleeve.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Перемешать"].isHittable)
        XCTAssertTrue(app.staticTexts[album].firstMatch.exists)
    }

    @MainActor func testPlayerFitsPhoneAndKeepsCoreActionsVisible() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Компактный плеер телефона")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-player", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        let lyrics = app.buttons["player.lyrics"]
        let speed = app.buttons["player.speed"]
        let output = app.descendants(matching: .any)["player.output"].firstMatch
        func checkFrame(_ name: String) {
            XCTAssertTrue(lyrics.waitForExistence(timeout: 10))
            let close = app.buttons["Свернуть плеер"]
            let transport = app.buttons["player.toggle"]
            XCTAssertTrue(close.isHittable && transport.isHittable && lyrics.isHittable && speed.isHittable)
            XCTAssertTrue(output.exists, app.debugDescription)
            XCTAssertFalse(app.scrollViews["player.readingScroll"].exists)
            let rect = app.windows.firstMatch.frame
            for item in [close, transport, lyrics, speed, output] {
                XCTAssertTrue(rect.insetBy(dx: -1, dy: -1).contains(item.frame), "\(name) \(item) \(item.frame) vs \(rect)")
                XCTAssertGreaterThanOrEqual(item.frame.height, 44, "\(name) \(item.identifier) \(item.label) \(item.frame)")
            }
            XCTAssertGreaterThanOrEqual(lyrics.frame.minY + 1, transport.frame.maxY)
            XCTAssertGreaterThan(transport.frame.minY, app.staticTexts["player.title"].frame.maxY)
            let initialY = transport.frame.midY
            let a = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.60))
            let b = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.34))
            a.press(forDuration: 0.15, thenDragTo: b)
            XCTAssertEqual(transport.frame.midY, initialY, accuracy: 1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        checkFrame("iPhone 15 portrait player")
        speed.tap()
        let rate = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "1.5", "1,5")).firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 8))
        rate.tap()
        XCTAssertTrue(rate.waitForNonExistence(timeout: 8))
        XCTAssertTrue((speed.value as? String)?.replacingOccurrences(of: ",", with: ".").contains("1.5") == true)
        lyrics.tap()
        let done = app.buttons["Готово"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(lyrics.waitForExistence(timeout: 8))
        XCTAssertTrue(lyrics.isHittable)
    }

    @MainActor func testExpandedPlayerTransportModes() throws {
        try XCTSkipUnless([UIUserInterfaceIdiom.phone, .pad].contains(UIDevice.current.userInterfaceIdiom), "Поворот плеера iPhone и iPad")
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-library.category", "Альбомы"]
        app.launch()
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 12))
        album.tap()
        let listen = app.buttons["Слушать"]
        XCTAssertTrue(listen.waitForExistence(timeout: 8))
        listen.tap()
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        app.buttons["player.open"].tap()

        let shuffle = app.buttons["player.shuffle"], repeatButton = app.buttons["player.repeat"]
        let title = app.staticTexts["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        let original = title.label
        func checkRow() {
            let buttons = [shuffle, app.buttons["player.previous"], app.buttons["player.toggle"], app.buttons["player.next"], repeatButton]
            for button in buttons {
                XCTAssertTrue(button.isHittable)
                XCTAssertTrue(app.frame.contains(button.frame))
                XCTAssertGreaterThanOrEqual(button.frame.width, 44 - 0.001)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44 - 0.001)
                XCTAssertEqual(button.frame.midY, shuffle.frame.midY, accuracy: 1)
            }
            for (left, right) in zip(buttons, buttons.dropFirst()) { XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX) }
        }
        checkRow()
        XCTAssertFalse(shuffle.isSelected)
        shuffle.tap()
        XCTAssertTrue(shuffle.isSelected)
        XCTAssertEqual(repeatButton.label, "Повтор выключен")
        repeatButton.tap()
        XCTAssertEqual(repeatButton.label, "Повтор всей очереди")
        XCTAssertTrue(repeatButton.isSelected)
        repeatButton.tap()
        XCTAssertEqual(repeatButton.label, "Повтор одного трека")

        XCUIDevice.shared.orientation = .landscapeLeft
        checkRow()
        XCTAssertTrue(shuffle.isSelected)
        XCTAssertEqual(repeatButton.label, "Повтор одного трека")
        XCUIDevice.shared.orientation = .portrait
        checkRow()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Transport shuffle and repeat one"; shot.lifetime = .keepAlways; add(shot)
        repeatButton.tap()
        XCTAssertEqual(repeatButton.label, "Повтор выключен")
        XCTAssertFalse(repeatButton.isSelected)
        shuffle.tap()
        XCTAssertFalse(shuffle.isSelected)
        XCTAssertEqual(title.label, original)
    }

    @MainActor func testPlayerKeepsUtilityPanelAtAccessibilitySize() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Крупный системный шрифт")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-player", "-AppleLanguages", "(ru)",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        let lyrics = app.buttons["player.lyrics"]
        XCTAssertTrue(lyrics.waitForExistence(timeout: 10))
        XCTAssertTrue(app.scrollViews["player.readingScroll"].exists)
        let initialY = lyrics.frame.midY
        app.scrollViews["player.readingScroll"].swipeUp()
        XCTAssertTrue(lyrics.isHittable)
        XCTAssertEqual(initialY, lyrics.frame.midY, accuracy: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "iPhone 15 accessible player"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testPlainAndSyncedLyricsUseSameReadableSize() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Сравнение текстов песен")
        let app = XCUIApplication()
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        app.launchArguments = ["--connect", server + "/player-fit-" + UUID().uuidString, "test", "demo",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-appearance.lyricsScale", "1"]
        app.launch()
        let home = app.buttons["home.openAlbum"]
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        home.tap()
        let play = app.buttons["Слушать"]
        XCTAssertTrue(play.waitForExistence(timeout: 8)); play.tap()
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 5)); pause.tap()
        app.buttons["player.open"].tap()
        let lyrics = app.buttons["player.lyrics"]
        let upNext = app.buttons["player.upNext"]
        XCTAssertTrue(upNext.waitForExistence(timeout: 8))
        XCTAssertTrue(upNext.isHittable && lyrics.isHittable)
        XCTAssertFalse(app.scrollViews["player.readingScroll"].exists)
        XCTAssertGreaterThanOrEqual(lyrics.frame.minY + 1, upNext.frame.maxY)
        let current = XCTAttachment(screenshot: app.screenshot())
        current.name = "iPhone 15 player with upcoming track"; current.lifetime = .keepAlways; add(current)
        let first = app.staticTexts["lyrics.line.0"]
        func showLyrics(_ name: String) -> CGFloat {
            XCTAssertTrue(lyrics.waitForExistence(timeout: 8)); lyrics.tap()
            XCTAssertTrue(first.waitForExistence(timeout: 8))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
            return first.frame.height
        }
        let synced = showLyrics("iPhone 15 timed lyrics")
        XCTAssertGreaterThan(synced, 22)
        app.buttons["Готово"].tap()
        app.buttons["player.next"].tap()
        let plain = showLyrics("iPhone 15 plain lyrics")
        XCTAssertEqual(first.label, "Первая строка без таймкодов")
        XCTAssertEqual(plain, synced, accuracy: 2)
        app.buttons["Увеличить текст"].tap()
        XCTAssertGreaterThan(first.frame.height, plain)
    }

    @MainActor func testListeningRoomOverviewAlbumAndQueue() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Компактная композиция iPhone")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
                               "-appearance.accent", "indigo", "-appearance.theme", "dark"]
        app.launch()
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        let listen = app.buttons["home.listen"]
        let album = app.buttons["home.openAlbum"]
        XCTAssertTrue(album.waitForExistence(timeout: 20))
        XCTAssertTrue(listen.isHittable && album.isHittable)
        XCTAssertTrue(app.staticTexts["Недавно добавлено"].isHittable)
        listen.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        XCTAssertEqual(listen.label, "Пауза")
        listen.tap()
        XCTAssertEqual(listen.label, "Продолжить")
        capture("overview-home")
        album.press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["Перемешать"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Слушать"].isHittable)
        capture("overview-album")
        mini.tap()
        XCTAssertTrue(app.buttons["player.queue"].waitForExistence(timeout: 10))
        capture("overview-player")
        app.buttons["player.queue"].tap()
        XCTAssertTrue(app.buttons["queue.close"].waitForExistence(timeout: 10))
        capture("overview-queue")
        app.buttons["queue.close"].tap()
        XCTAssertTrue(app.buttons["player.queue"].isHittable)
    }

    @MainActor func testCatalogSearchAndSettingsNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
                               "-appearance.libraryGrid", "YES", "-library.category", "Альбомы"]
        #if targetEnvironment(macCatalyst)
        // Задаём историю только в NSArgumentDomain этого запуска. На общем Mac системная клавиатура
        // может уйти в другое окно, поэтому ввод проверяем на симуляторе, а здесь повторяем запрос.
        let history = Data("[\"North\"]".utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-search.history", "<" + history + ">"]
        #endif
        app.launch()

        func activate(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 12), element.debugDescription)
            #if targetEnvironment(macCatalyst)
            element.click()
            #else
            element.press(forDuration: 0.12)
            #endif
        }
        func capture(_ name: String) {
            let photo = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            photo.name = name
            photo.lifetime = .keepAlways
            add(photo)
        }

        #if targetEnvironment(macCatalyst)
        activate(app.buttons["mac.sidebar.albums"])
        #else
        selectTab("Медиатека", in: app)
        #endif
        let layout = app.buttons["library.change-layout"].firstMatch
        XCTAssertTrue(layout.waitForExistence(timeout: 12))
        let showsGrid = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Показать списком"), object: layout)
        XCTAssertEqual(XCTWaiter.wait(for: [showsGrid], timeout: 8), .completed)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10))
        capture("Library grid")
        activate(layout)
        let showsList = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Показать сеткой"), object: layout)
        XCTAssertEqual(XCTWaiter.wait(for: [showsList], timeout: 8), .completed)
        activate(layout)

        #if targetEnvironment(macCatalyst)
        activate(app.buttons["mac.sidebar.search"])
        #else
        selectTab("Поиск", in: app)
        #endif
        let field = app.descendants(matching: .any)["search.field"].firstMatch
        #if targetEnvironment(macCatalyst)
        let recent = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "North")).firstMatch
        activate(recent)
        #else
        if UIDevice.current.userInterfaceIdiom == .pad {
            let input = app.searchFields["search.field"].firstMatch
            XCTAssertTrue(input.waitForExistence(timeout: 12))
            let leading = input.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            leading.withOffset(CGVector(dx: 80, dy: 0)).tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8), app.debugDescription)
            app.typeText("North")
        } else {
            activate(field)
            field.typeText("North")
        }
        #endif
        let entered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "North"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 8), .completed, app.debugDescription)
        let albums = app.buttons["search.filter.Альбомы"]
        activate(albums)
        let matched = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Afterglow")).firstMatch
        XCTAssertTrue(matched.waitForExistence(timeout: 10))
        capture("Search album results")
        #if targetEnvironment(macCatalyst)
        activate(matched)
        #else
        if UIDevice.current.userInterfaceIdiom == .pad {
            let leading = matched.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            leading.withOffset(CGVector(dx: 24, dy: 0)).tap()
        } else {
            activate(matched)
        }
        #endif
        XCTAssertTrue(app.buttons["Слушать"].waitForExistence(timeout: 12))

        #if targetEnvironment(macCatalyst)
        activate(app.buttons["mac.settings"])
        #else
        selectTab("Обзор", in: app)
        activate(app.buttons["Настройки"])
        #endif
        let shortcuts = app.descendants(matching: .any)["settings.stats"].firstMatch
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 10))
        capture("Settings")
        let sections = app.descendants(matching: .any)["settings.sections"].firstMatch
        activate(sections)
        #if targetEnvironment(macCatalyst)
        activate(app.menuItems["О приложении"].firstMatch)
        #else
        activate(app.buttons["О приложении"].firstMatch)
        #endif
        let language = app.buttons["settings.language"].firstMatch
        let reachedAbout = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: language)
        XCTAssertEqual(XCTWaiter.wait(for: [reachedAbout], timeout: 8), .completed, app.debugDescription)
        capture("Settings about")
    }

    @MainActor func testWidePlayerUtilities() throws {
        #if !targetEnvironment(macCatalyst)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Проверка нижней панели планшета")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        #if targetEnvironment(macCatalyst)
        app.launchArguments += ["-appearance.theme", "dark"]
        #else
        app.launchArguments += ["-appearance.theme", "light"]
        #endif
        app.launch()
        func activate(_ element: XCUIElement) {
            #if targetEnvironment(macCatalyst)
            element.click()
            #else
            element.press(forDuration: 0.15)
            #endif
        }
        // Системный выбор вывода проверяем при активной аудиосессии с настоящей демозаписью.
        let play = app.buttons["home.listen"]
        XCTAssertTrue(play.waitForExistence(timeout: 18))
        activate(play)
        let open = app.buttons["player.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        if play.label == "Пауза" { activate(play) }
        let lyrics = app.buttons["player.lyrics"]
        for _ in 0..<2 where !lyrics.exists {
            activate(open)
            _ = lyrics.waitForExistence(timeout: 4)
        }
        let speed = app.descendants(matching: .any)["player.speed"].firstMatch
        let output = app.descendants(matching: .any)["player.output"].firstMatch
        XCTAssertTrue(lyrics.waitForExistence(timeout: 15))
        XCTAssertTrue(speed.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(speed.isHittable, speed.debugDescription)
        XCTAssertTrue(output.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(output.isHittable)
        let more = app.descendants(matching: .any)["player.more"].firstMatch
        for action in [lyrics, speed, output, more] {
            XCTAssertGreaterThanOrEqual(action.frame.width, 44)
            XCTAssertGreaterThanOrEqual(action.frame.height, 44)
        }
        let panel = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        panel.name = "Player utility bar"
        panel.lifetime = .keepAlways
        add(panel)

        activate(lyrics)
        let close = app.buttons["Готово"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        activate(close)
        XCTAssertTrue(lyrics.waitForExistence(timeout: 8))

        func speedOption(_ label: String) -> XCUIElement {
            #if targetEnvironment(macCatalyst)
            app.menuItems[label].firstMatch
            #else
            app.buttons[label].firstMatch
            #endif
        }
        let original = speed.value as? String ?? "1×"
        let newSpeed = original == "2×" ? "1×" : "2×"
        activate(speed)
        let option = speedOption(newSpeed)
        XCTAssertTrue(option.waitForExistence(timeout: 8), app.debugDescription)
        activate(option)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", newSpeed), object: speed)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        activate(speed)
        activate(speedOption(original))

        let nativeButton = output.buttons.firstMatch
        activate(nativeButton.exists ? nativeButton : output)
        let covered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: output)
        _ = XCTWaiter.wait(for: [covered], timeout: 3)
        #if targetEnvironment(macCatalyst)
        let picker = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        #else
        let picker = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #endif
        picker.name = "System audio output picker"
        picker.lifetime = .keepAlways
        add(picker)
    }

    @MainActor func testPhoneWaveformSeeksBundledAudio() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Нативная шкала телефона")
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
                               "-appearance.accent", "indigo", "-library.category", "Альбомы"]
        app.launch()
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 12))
        album.press(forDuration: 0.15)
        let play = app.buttons["Слушать"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.press(forDuration: 0.15)
        let open = app.buttons["player.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.press(forDuration: 0.15)
        let wave = app.sliders["player.waveform"]
        XCTAssertTrue(wave.waitForExistence(timeout: 10))
        XCTAssertEqual(wave.label, "Позиция воспроизведения")
        let elapsed = app.staticTexts["player.elapsed"]
        let running = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", "0:00"), object: elapsed)
        XCTAssertEqual(XCTWaiter.wait(for: [running], timeout: 8), .completed)
        let toggle = app.buttons["player.toggle"]
        if toggle.label == "Пауза" { toggle.tap() }
        XCTAssertEqual(toggle.label, "Воспроизвести")
        wave.adjust(toNormalizedSliderPosition: 0.25)
        let first = elapsed.label
        wave.adjust(toNormalizedSliderPosition: 0.65)
        XCTAssertNotEqual(elapsed.label, first)
        XCTAssertEqual(toggle.label, "Воспроизвести")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "iPhone local waveform"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testPhoneReturnsFromSearchToPlaylistOccurrenceAfterReordering() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Сценарий компактного плеера")
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let session = UUID().uuidString
        let name = "Ночная дорога " + session.prefix(6)
        try await createPlaylist(name, ids: ["t0", "t1", "t0", "t2"], server: server)
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/source-" + session, "test", "demo", "-downloads.prepareQueue", "NO",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-library.category", "Плейлисты"]
        app.launch()
        selectTab("Медиатека", in: app)
        let namedPlaylist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(namedPlaylist.waitForExistence(timeout: 15))
        namedPlaylist.tap()
        let listen = app.buttons["Слушать"]
        XCTAssertTrue(app.buttons["playlist.track.0"].waitForExistence(timeout: 10))
        listen.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 6))
        pause.tap()

        selectTab("Поиск", in: app)
        mini.tap()
        let title = app.staticTexts["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "Тестовый трек 1")
        XCTAssertTrue(app.sliders["Позиция воспроизведения"].isHittable)
        XCTAssertFalse(app.sliders["player.waveform"].exists)
        let source = app.buttons["player.sourcePlaylist"]
        XCTAssertTrue(source.label.contains(name))
        app.buttons["player.cover"].tap()
        XCTAssertTrue(app.buttons["player.cover"].isSelected)
        app.buttons["player.record"].tap()
        XCTAssertTrue(app.buttons["player.record"].isSelected)
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        capture("iPhone playlist player")
        app.buttons["player.queue"].tap()
        let more = app.buttons["queue.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        capture("iPhone playlist queue")
        more.tap()
        app.buttons["Изменить"].tap()
        app.buttons["queue.move.t1"].tap()
        app.buttons["Ниже"].tap()
        let done = app.buttons["queue.close"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 8))
        let next = app.buttons["player.upNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(next.label.contains("Тестовый трек 1"), next.label)
        XCTAssertTrue(app.buttons["player.next"].isHittable)
        app.buttons["player.next"].tap()
        let toggle = app.buttons["player.toggle"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Пауза"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 6), .completed)
        toggle.tap()
        XCTAssertEqual(title.label, "Тестовый трек 1")
        source.tap()
        let current = app.buttons["playlist.track.2"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        XCTAssertTrue(current.isHittable)
        XCTAssertTrue(current.isSelected)
        XCTAssertFalse(app.buttons["playlist.track.0"].isSelected)
        XCTAssertTrue(app.navigationBars[name].exists)
        capture("iPhone return to playlist")
    }

    @MainActor func testWidePlayerReturnsToDuplicateInPlaylist() async throws {
        func activate(_ element: XCUIElement) {
            #if targetEnvironment(macCatalyst)
            element.click()
            #else
            element.tap()
            #endif
        }
        #if !targetEnvironment(macCatalyst)
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Навигация планшета")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        #endif
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let session = UUID().uuidString
        let name = "Плейлист " + session.prefix(6)
        try await createPlaylist(name, ids: ["t0", "t1", "t0", "t2"], server: server)
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/source-" + session, "test", "demo", "-downloads.prepareQueue", "NO",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-library.category", "Плейлисты"]
        app.launch()
        #if targetEnvironment(macCatalyst)
        let playlist = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                        "mac.sidebar.playlist.", name)).firstMatch
        #else
        selectTab("Медиатека", in: app)
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        #endif
        XCTAssertTrue(playlist.waitForExistence(timeout: 15))
        activate(playlist)
        let track = app.buttons["playlist.track.2"]
        XCTAssertTrue(track.waitForExistence(timeout: 10), app.debugDescription)
        activate(track)
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 6))
        activate(pause)
        #if targetEnvironment(macCatalyst)
        activate(app.buttons["mac.sidebar.search"])
        #else
        selectTab("Поиск", in: app)
        #endif
        activate(app.buttons["player.open"])
        let source = app.buttons["player.sourcePlaylist"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertTrue(source.label.contains(name))
        activate(source)
        XCTAssertTrue(track.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(track.isSelected)
        XCTAssertFalse(app.buttons["playlist.track.0"].isSelected)
    }

    @MainActor func testPlaylistListenKeepsOrderAndShuffleIsExplicit() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let name = "Ordered playlist " + UUID().uuidString.prefix(8)
        try await createPlaylist(name, ids: ["t0", "t1", "t2"], server: server)

        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/playlist-order-" + UUID().uuidString, "test", "demo", "-AppleLanguages", "(ru)"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Недавно добавлено"].waitForExistence(timeout: 25))
        // Другие проверки сохраняют очередь в общем моке; тест начинает свой плейлист.
        if app.buttons["Закрыть"].firstMatch.waitForExistence(timeout: 2) { app.buttons["Закрыть"].firstMatch.tap() }
        selectTab("Медиатека", in: app)
        let category = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Плейлисты")).firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 10))
        for _ in 0..<4 where !category.isHittable { app.scrollViews.element(boundBy: 1).swipeLeft() }
        category.tap()
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 10))
        playlist.tap()
        let listen = app.buttons["Слушать"]
        XCTAssertTrue(listen.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 1")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(listen.isEnabled)

        func openPlayer() {
            XCTAssertTrue(app.buttons["player.open"].waitForExistence(timeout: 10))
            app.buttons["player.open"].tap()
            XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 10))
            if app.buttons["player.toggle"].label == "Пауза" { app.buttons["player.toggle"].tap() }
        }
        func checkOrdered() {
            XCTAssertTrue(app.buttons["Перемешивать"].exists, "«Слушать» не должно вызывать соседнюю кнопку перемешивания")
            XCTAssertFalse(app.buttons["Выключить перемешивание"].exists)
            for index in 1...3 {
                let title = app.staticTexts["player.title"]
                let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Тестовый трек \(index)"), object: title)
                XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed)
                if index < 3 { app.buttons["player.next"].tap() }
            }
        }
        listen.press(forDuration: 0.15)
        openPlayer()
        checkOrdered()
        func closePlayer() {
            let close = app.buttons["Свернуть плеер"]
            for _ in 0..<3 where close.exists {
                close.tap()
                let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["player.title"])
                if XCTWaiter.wait(for: [hidden], timeout: 3) == .completed { break }
            }
        }
        closePlayer()
        app.buttons["Перемешать"].tap()
        openPlayer()
        XCTAssertTrue(app.buttons["Выключить перемешивание"].exists)
        closePlayer()
        listen.press(forDuration: 0.15)
        openPlayer()
        checkOrdered()
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Playlist ordered playback"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor func testPlaylistReturnScrollsToOffscreenDuplicate() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Сценарий компактного плеера")
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let session = UUID().uuidString
        let name = "Длинный плейлист " + session.prefix(6)
        let ids = Array(repeating: "t1", count: 22) + ["t0", "t2", "t0"] + Array(repeating: "t2", count: 5)
        try await createPlaylist(name, ids: ids, server: server)
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/deep-return-" + session, "test", "demo",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-library.category", "Плейлисты"]
        app.launch()
        selectTab("Медиатека", in: app)
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 15))
        playlist.tap()
        XCTAssertTrue(app.buttons["playlist.track.0"].waitForExistence(timeout: 10))
        let target = app.buttons["playlist.track.24"]
        func targetVisible() -> Bool { target.exists && target.isHittable }
        XCTAssertFalse(targetVisible())
        for _ in 0..<10 where !targetVisible() { app.swipeUp() }
        XCTAssertTrue(targetVisible())
        target.tap()
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()

        // Открываем список с начала: положение старого экрана не должно помочь автопрокрутке.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(playlist.waitForExistence(timeout: 8))
        playlist.tap()
        XCTAssertTrue(app.buttons["playlist.track.0"].waitForExistence(timeout: 8))
        XCTAssertFalse(targetVisible())
        app.buttons["player.open"].tap()
        let source = app.buttons["player.sourcePlaylist"]
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        XCTAssertTrue(source.label.contains(name))
        source.tap()
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: 10), .completed)
        XCTAssertTrue(target.isSelected)
        XCTAssertFalse(app.buttons["playlist.track.22"].isSelected)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "iPhone playlist return to row 25"
        capture.lifetime = .keepAlways
        add(capture)
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor private func createPlaylist(_ name: String, ids: [String], server: String) async throws {
        let salt = UUID().uuidString
        let token = Insecure.MD5.hash(data: Data(("demo" + salt).utf8)).map { String(format: "%02x", $0) }.joined()
        var url = URLComponents(string: server + "/rest/createPlaylist.view")!
        url.queryItems = ["u": "test", "t": token, "s": salt, "v": "1.16.1", "c": "PlaylistOrderTest", "f": "json", "name": name]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
            + ids.map { URLQueryItem(name: "songId", value: $0) }
        let (_, response) = try await URLSession.shared.data(from: url.url!)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    @MainActor func testCompletedOriginalStreamCorrectsAlbumAfterRelaunch() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let (wav, _) = try await URLSession.shared.data(from: URL(string: server + "/radio")!)
        let seconds = (wav.count - 44) / 44_100
        try XCTSkipUnless((1...12).contains(seconds), "Short audio fixture required")
        let app = XCUIApplication()
        let path = server + "/audit-duration-" + UUID().uuidString
        app.launchArguments = ["--connect", path, "test", "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
                               "-quality.wifi", "original", "-quality.cellular", "original",
                               "-downloads.prepareQueue", "NO", "-downloads.autoFavorites", "NO"]
        func openAlbum() {
            let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mock Album'")).firstMatch
            XCTAssertTrue(album.waitForExistence(timeout: 20), app.debugDescription)
            let summary = app.staticTexts["album.summary"]
            for _ in 0..<2 where !summary.exists { album.tap(); _ = summary.waitForExistence(timeout: 4) }
            XCTAssertTrue(summary.exists)
        }
        let total = String(format: "%d:%02d", seconds * 3 / 60, seconds * 3 % 60)
        let predicate = NSPredicate(format: "label ENDSWITH %@", total)
        app.launch()
        openAlbum()
        XCTAssertFalse(predicate.evaluate(with: app.staticTexts["album.summary"]))
        app.buttons["Слушать"].firstMatch.tap()
        let updated = XCTNSPredicateExpectation(predicate: predicate, object: app.staticTexts["album.summary"])
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: Double(seconds) + 18), .completed)
        app.terminate(); app.launch()
        openAlbum()
        XCTAssertTrue(predicate.evaluate(with: app.staticTexts["album.summary"]))
    }

    @MainActor func testPinnedPlaylistColdStartWithoutServer() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let route = "audit-duration-" + UUID().uuidString
        let name = "Offline " + route.suffix(8)
        try await createPlaylist(name, ids: ["t0", "t1", "t0", "t2"], server: server)
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/" + route, "test", "demo", "-AppleLanguages", "(ru)",
                               "-AppleLocale", "ru_RU", "-library.category", "Плейлисты"]
        func openPlaylist() {
            selectTab("Медиатека", in: app)
            let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", String(name))).firstMatch
            XCTAssertTrue(playlist.waitForExistence(timeout: 20), app.debugDescription)
            playlist.tap()
        }
        let (wav, _) = try await URLSession.shared.data(from: URL(string: server + "/radio")!)
        let seconds = (wav.count - 44) / 44_100
        func clock(_ value: Int) -> String { String(format: "%d:%02d", value / 60, value % 60) }
        func checkAlbum(_ total: Int, track: Int) {
            selectTab("Обзор", in: app)
            let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Mock Album")).firstMatch
            XCTAssertTrue(album.waitForExistence(timeout: 15))
            let summary = app.staticTexts["album.summary"]
            for _ in 0..<3 where !summary.exists {
                album.press(forDuration: 0.15)
                _ = summary.waitForExistence(timeout: 4)
            }
            XCTAssertTrue(summary.exists, app.debugDescription)
            let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label ENDSWITH %@", clock(total)), object: summary)
            XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 12), .completed)
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Тестовый трек 1", clock(track))).firstMatch
            XCTAssertTrue(row.exists)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "Album duration " + clock(total).replacingOccurrences(of: ":", with: "-")
            image.lifetime = .keepAlways
            add(image)
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        app.launch()
        checkAlbum(seconds * 3 + 100, track: seconds + 100)
        openPlaylist()
        let pin = app.buttons["playlist.pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 12))
        pin.tap()
        let ready = app.staticTexts["playlist.ready"]
        let complete = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Готово 4 из 4"), object: ready)
        XCTAssertEqual(XCTWaiter.wait(for: [complete], timeout: 40), .completed)
        checkAlbum(seconds * 3, track: seconds)
        app.terminate()
        func setMode(_ mode: String) async throws {
            var request = URLRequest(url: URL(string: server + "/__test/" + mode + "/" + route)!)
            request.httpMethod = "POST"
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertEqual(String(data: data, encoding: .utf8), "ok")
        }
        try await setMode("offline")
        app.launch()
        selectTab("Обзор", in: app)
        XCTAssertTrue(app.staticTexts["Нет связи с сервером"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Повторить"].firstMatch.exists)
        XCTAssertFalse(app.buttons["home.device.start"].exists)
        XCTAssertFalse(app.buttons["home.device.toggle"].exists)
        selectTab("Поиск", in: app)
        let field = app.descendants(matching: .any)["search.field"].firstMatch
        field.tap(); field.typeText(String(name) + "\n")
        let savedList = app.buttons[String(name)].firstMatch
        XCTAssertTrue(savedList.waitForExistence(timeout: 8))
        savedList.tap()
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        XCTAssertEqual(ready.label, "Готово 4 из 4")
        let downloads = app.buttons["offline.downloads"]
        XCTAssertTrue(downloads.waitForExistence(timeout: 15))
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertLessThanOrEqual(downloads.frame.maxY, back.frame.minY + 1)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "503")).firstMatch.exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Pinned playlist offline"; image.lifetime = .keepAlways; add(image)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 1")).count, 2)
        app.buttons["Слушать"].tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        let title = app.staticTexts["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Тестовый трек 1")
        if app.buttons["player.toggle"].label == "Пауза" { app.buttons["player.toggle"].tap() }
        for expected in ["Тестовый трек 2", "Тестовый трек 1", "Тестовый трек 3"] {
            app.buttons["player.next"].tap()
            let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: title)
            XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 5), .completed)
        }
        try await setMode("online")
    }

    @MainActor func testPinnedAdditionStartsWithoutReopeningAndReportsQuota() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let route = "pin-quota-" + UUID().uuidString
        let name = "Quota " + String(route.suffix(8))
        try await createPlaylist(name, ids: ["t0"], server: server)
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/" + route, "test", "demo", "-AppleLanguages", "(ru)",
                               "-AppleLocale", "ru_RU", "-library.category", "Плейлисты", "-downloads.limitGB", "0.00050"]
        let ready = app.staticTexts["playlist.ready"]
        let playlist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        func openPlaylist() {
            selectTab("Медиатека", in: app)
            if !ready.exists {
                XCTAssertTrue(playlist.waitForExistence(timeout: 15), app.debugDescription)
                playlist.tap()
            }
        }
        func checkReady(_ label: String) {
            let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: ready)
            XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 25), .completed, app.debugDescription)
        }
        app.launch()
        openPlaylist()
        let pin = app.buttons["playlist.pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 12))
        pin.tap()
        checkReady("Готово 1 из 1")
        selectTab("Обзор", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 2")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        row.press(forDuration: 1)
        app.buttons["Добавить в плейлист…"].tap()
        XCTAssertTrue(playlist.waitForExistence(timeout: 12))
        playlist.tap()
        let waiting = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Ожидает свободного места")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 18), app.debugDescription)
        openPlaylist()
        checkReady("Готово 1 из 2")
        XCTAssertTrue(app.staticTexts["Ожидает свободного места"].exists)
        app.terminate()
        app.launchArguments[app.launchArguments.count - 1] = "0"
        app.launch()
        openPlaylist()
        checkReady("Готово 2 из 2")
    }

    @MainActor func testCheckAlbumFindsNewTrack() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let route = "album-" + UUID().uuidString
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/" + route, "test", "demo", "-AppleLanguages", "(ru)"]
        app.launch()
        let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Mock Album")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        album.tap()
        let checked = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Состав проверен")).firstMatch
        XCTAssertTrue(checked.waitForExistence(timeout: 10))
        var request = URLRequest(url: URL(string: server + "/__test/append-album-track/" + route)!)
        request.httpMethod = "POST"
        let (response, _) = try await URLSession.shared.data(for: request)
        XCTAssertEqual(String(data: response, encoding: .utf8), "ok")
        func check() {
            app.buttons["Действия с альбомом"].tap()
            app.buttons["Проверить обновления"].tap()
        }
        check()
        let added = app.buttons["Новые треки: 1"]
        XCTAssertTrue(added.waitForExistence(timeout: 15))
        added.tap()
        let track = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Похожий трек")).firstMatch
        XCTAssertTrue(track.isHittable)
        check()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: added)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed)
    }

    @MainActor func testSelectedServerPreservesQueue() {
        let app = XCUIApplication()
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        app.launchArguments = ["--connect", server + "/account-" + UUID().uuidString, "test", "demo",
                               "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 2")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        let title = app.staticTexts["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let toggle = app.buttons["player.toggle"]
        if toggle.label == "Пауза" { toggle.tap() }
        XCTAssertEqual(title.label, "Тестовый трек 2")
        app.buttons["Свернуть плеер"].tap()
        app.buttons["Настройки"].tap()
        let active = app.buttons["settings.active-server"]
        XCTAssertTrue(active.waitForExistence(timeout: 10))
        active.tap()
        app.buttons["Готово"].tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Тестовый трек 2")
        app.buttons["player.next"].tap()
        XCTAssertEqual(title.label, "Тестовый трек 1")
    }

    @MainActor func testTailscaleHTTPGuidanceWhileEditingServerAddress() {
        let app = XCUIApplication()
        app.launchArguments = ["-library.startMode", "welcome", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let open = app.buttons["welcome.server"]
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        open.tap()
        let address = app.textFields["https://music.example.com"]
        if !address.waitForExistence(timeout: 4), open.isHittable { open.tap() }
        XCTAssertTrue(address.waitForExistence(timeout: 12), app.debugDescription)
        let login = app.textFields["Username"]
        login.tap()
        login.typeText("test")
        let secret = app.secureTextFields.firstMatch
        secret.tap()
        secret.typeText("test")
        let hint = app.staticTexts["connection.addressHint"]
        let submit = app.buttons["connection.submit"]
        let error = app.staticTexts["connection.error"]
        address.tap()
        func enterAddress(_ text: String) {
            if let value = address.value as? String, value != address.placeholderValue {
                address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            address.typeText(text)
        }
        enterAddress("http://nas.tail.ts.net:4533/music")
        XCTAssertTrue(hint.waitForExistence(timeout: 4))
        XCTAssertTrue(hint.label.contains("Turn on Tailscale"))
        XCTAssertTrue(hint.label.contains("port and path"))
        XCTAssertTrue(submit.isEnabled)
        XCTAssertFalse(error.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Tailscale HTTP guidance"
        attachment.lifetime = .keepAlways
        add(attachment)
        enterAddress("http://nas.ts.net.example")
        XCTAssertTrue(hint.label.contains("This address requires HTTPS"))
        XCTAssertFalse(submit.isEnabled)
        for accepted in ["https://nas.tail.ts.net", "http://nas:4533/music", "http://100.101.102.103:4533/music"] {
            enterAddress(accepted)
            XCTAssertFalse(hint.exists, accepted)
            XCTAssertTrue(submit.isEnabled, accepted)
        }
        enterAddress("not-a-server")
        address.typeText("\n")
        submit.press(forDuration: 0.15)
        XCTAssertTrue(error.waitForExistence(timeout: 8))
        address.tap()
        enterAddress("http://nas:4533")
        XCTAssertFalse(error.exists)
        XCTAssertFalse(hint.exists)
        XCTAssertTrue(submit.isEnabled)
    }

    @MainActor func testOnDeviceFirstLaunchPersistsAndConnectsFromSettings() {
        let app = XCUIApplication()
        let locale = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchArguments = locale + ["-library.startMode", "welcome"]
        app.launch()
        let start = app.buttons["welcome.device"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        XCTAssertFalse(app.textFields.firstMatch.exists)
        let welcome = XCTAttachment(screenshot: app.screenshot())
        welcome.name = "Welcome"
        welcome.lifetime = .keepAlways
        add(welcome)
        start.tap()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        app.terminate()
        app.launchArguments = locale
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        XCTAssertFalse(start.exists)
        settings.tap()
        XCTAssertTrue(app.staticTexts["Только на устройстве"].waitForExistence(timeout: 8))
        app.buttons["settings.connect-server"].tap()
        XCTAssertTrue(app.textFields["https://music.example.com"].waitForExistence(timeout: 8))
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(app.buttons["settings.connect-server"].waitForExistence(timeout: 8))
    }

    @MainActor func testLegacyOnDeviceLibrarySkipsWelcome() {
        let app = XCUIApplication()
        app.launchArguments = ["-library.startMode", "legacy", "-library.onDeviceOnly", "YES", "-AppleLanguages", "(ru)"]
        app.launch()
        XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["welcome.device"].exists)
        app.buttons["Настройки"].tap()
        XCTAssertTrue(app.staticTexts["Только на устройстве"].waitForExistence(timeout: 8))
    }

    @MainActor func testHandoffFromSecondAppleInstallationKeepsRepeatedSong() async throws {
        guard let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_AUDIO_SERVER"] else { throw XCTSkip("Нужен мок с длинной записью") }
        let route = server + "/handoff-" + UUID().uuidString
        let salt = UUID().uuidString
        let token = Insecure.MD5.hash(data: Data(("demo" + salt).utf8)).map { String(format: "%02x", $0) }.joined()
        var save = URLComponents(string: route + "/rest/savePlayQueueByIndex.view")!
        save.queryItems = ["u": "test", "t": token, "s": salt, "v": "1.16.1", "f": "json",
                           "c": "Nocturne-" + UUID().uuidString, "currentIndex": "2", "position": "12000"]
            .map { URLQueryItem(name: $0.key, value: $0.value) } + ["t0","t1","t0","t2"].map { URLQueryItem(name: "id", value: $0) }
        let (data, _) = try await URLSession.shared.data(from: save.url!)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        XCTAssertEqual(body["subsonic-response"]?["status"] as? String, "ok")
        let app = XCUIApplication()
        app.launchArguments = ["--connect", route, "test", "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let resume = app.buttons["Продолжить"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "0:12")).firstMatch.exists)
        resume.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        mini.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.5)).tap()
        let title = app.staticTexts["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "Тестовый трек 1")
        let seconds = app.staticTexts["player.elapsed"].label.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
        XCTAssertGreaterThanOrEqual(seconds, 12)
        app.buttons["player.next"].tap()
        XCTAssertEqual(title.label, "Тестовый трек 3")
    }

    @MainActor func testNewestTrackFromOlderAlbumAndPlaylistSearch() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let route = "collection-" + UUID().uuidString
        let name = "Indigo " + route.suffix(7)
        try await createPlaylist(name, ids: ["t0", "t1"], server: server + "/" + route)
        var append = URLRequest(url: URL(string: server + "/__test/append-album-track/" + route)!)
        append.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: append)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/" + route, "test", "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let allTracks = app.buttons["home.all-new-tracks"].firstMatch
        for _ in 0..<4 where !allTracks.isHittable { app.swipeUp() }
        XCTAssertTrue(allTracks.waitForExistence(timeout: 10), app.debugDescription)
        allTracks.tap()
        let inserted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Похожий трек")).firstMatch
        XCTAssertTrue(inserted.waitForExistence(timeout: 8), app.debugDescription)
        selectTab("Поиск", in: app)
        let field = app.descendants(matching: .any)["search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText(String(name))
        let found = app.buttons[String(name)].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 8), app.debugDescription)
        found.tap()
        XCTAssertTrue(app.buttons["playlist.track.0"].waitForExistence(timeout: 8))
    }

    @MainActor func testImportedAudioInConnectedSearch() {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server, "test", "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let add = app.buttons["Добавить музыку"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        app.buttons["По ссылке"].tap()
        let address = app.textFields["web.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(server + "/radio")
        app.buttons["Скачать"].tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: address)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 20), .completed)
        selectTab("Поиск", in: app)
        let field = app.descendants(matching: .any)["search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("radio")
        let local = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "radio")).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription)
        local.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        let title = app.staticTexts["player.title"]
        for _ in 0..<2 where !title.exists {
            mini.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.5)).tap()
            _ = title.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(title.exists, app.debugDescription)
        let heart = app.buttons["В избранное"].firstMatch
        if heart.waitForExistence(timeout: 2) { heart.tap() }
        XCTAssertTrue(app.buttons["Убрать из избранного"].waitForExistence(timeout: 5))
        app.buttons["player.more"].tap()
        let addToPlaylist = app.buttons["Добавить в плейлист…"].firstMatch
        XCTAssertTrue(addToPlaylist.waitForExistence(timeout: 8))
        addToPlaylist.tap()
        let newPlaylist = app.buttons["Новый плейлист"].firstMatch
        XCTAssertTrue(newPlaylist.waitForExistence(timeout: 8))
        newPlaylist.tap()
        let create = app.alerts.firstMatch
        let name = "Device " + UUID().uuidString.prefix(6)
        create.textFields.firstMatch.typeText(name)
        create.buttons["Создать"].tap()
        XCTAssertTrue(newPlaylist.waitForNonExistence(timeout: 8))
        app.terminate()
        app.launchArguments = ["-library.startMode", "device", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        selectTab("Поиск", in: app)
        field.tap(); field.typeText(name)
        let saved = app.buttons[name].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8), app.debugDescription)
        saved.tap()
        XCTAssertTrue(app.buttons["playlist.track.0"].waitForExistence(timeout: 8))

    }

    @MainActor private func selectTab(_ name: String, in app: XCUIApplication) {
        // На iPad вкладки находятся в верхней панели, которая не всегда имеет тип TabBar.
        let item = app.tabBars.buttons[name].firstMatch
        let tab = item.exists ? item : app.buttons[name].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.press(forDuration: 0.15)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
        if XCTWaiter.wait(for: [selected], timeout: 5) != .completed {
            // Во время появления системной панели первый тап может попасть в переходную анимацию.
            tab.press(forDuration: 0.15)
            let retry = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [retry], timeout: 10), .completed)
        }
    }

    #if !targetEnvironment(macCatalyst)
    @MainActor func testWideQueueKeepsAlbumInteractive() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Широкая панель доступна на iPad")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-library.category", "Альбомы"]
        app.launch()
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        let listen = app.buttons["Слушать"]
        for _ in 0..<2 where !listen.exists {
            album.press(forDuration: 0.15)
            _ = listen.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(listen.exists)
        listen.tap()
        let queue = app.buttons["mini.queue"]
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.press(forDuration: 0.15)
        let done = app.buttons["Готово"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(listen.isHittable)
        XCTAssertTrue(app.buttons["queue.more"].exists)
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "iPad album and queue"; image.lifetime = .keepAlways; add(image)
        done.tap()
        XCTAssertTrue(listen.isHittable)
    }

    @MainActor func testTabletPlayerAdaptsToRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Компоновка планшета")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-library.category", "Альбомы"]
        app.launch()

        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        let listen = app.buttons["Слушать"]
        for _ in 0..<2 where !listen.exists {
            album.press(forDuration: 0.15)
            _ = listen.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(listen.exists)
        XCTAssertLessThan(listen.frame.midX, app.staticTexts["Треки"].frame.minX)
        capture("iPad landscape album")
        listen.tap()
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        app.buttons["player.open"].tap()

        let title = app.staticTexts["player.title"]
        let record = app.buttons["player.record"]
        let cover = app.buttons["player.cover"]
        let queue = app.buttons["player.queue"]
        let done = app.buttons["queue.close"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Первый свет")
        XCTAssertTrue(app.sliders["player.waveform"].waitForExistence(timeout: 10))
        XCTAssertLessThan(record.frame.maxX, title.frame.minX)
        capture("iPad landscape player")
        queue.press(forDuration: 0.15)
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["queue.toggle"].exists)
        XCTAssertTrue(cover.isHittable)
        cover.tap()
        XCTAssertTrue(cover.isSelected)
        record.tap()
        XCTAssertTrue(record.isSelected)
        capture("iPad landscape player and queue")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        done.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        XCTAssertLessThanOrEqual(record.frame.maxY, title.frame.minY)
        capture("iPad portrait player")
        queue.press(forDuration: 0.15)
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        XCTAssertTrue(record.isHittable)
        done.tap()
        app.buttons["Свернуть плеер"].tap()
        XCTAssertTrue(listen.waitForExistence(timeout: 8))
    }

    @MainActor func testAlbumPlayerAcrossTabsAndAccent() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-appearance.accent", "indigo", "-library.category", "Альбомы"]
        app.launch()

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 20))
        let appearance = app.buttons["Оформление"]
        for _ in 0..<3 where !appearance.exists {
            app.buttons["Настройки"].press(forDuration: 0.15)
            _ = appearance.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(appearance.exists)
        appearance.tap()
        let indigo = app.buttons["appearance.accent.indigo"]
        XCTAssertTrue(indigo.waitForExistence(timeout: 10))
        XCTAssertTrue(indigo.isSelected)
        let cobalt = app.buttons["appearance.accent.cobalt"]
        cobalt.tap()
        XCTAssertTrue(cobalt.isSelected)
        app.buttons["appearance.accent.iris"].tap()
        app.buttons["appearance.accent.custom"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["appearance.custom.picker"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<3 where !indigo.isSelected {
            indigo.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: indigo)
            _ = XCTWaiter.wait(for: [selected], timeout: 3)
        }
        XCTAssertTrue(indigo.isSelected)
        capture("Appearance")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Готово"].tap()
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        let listen = app.buttons["Слушать"]
        for _ in 0..<3 where !listen.exists {
            album.press(forDuration: 0.15)
            _ = listen.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(listen.exists)
        capture("Album")
        listen.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        // Короткая демозапись не должна успеть смениться, пока тест переключает вкладки.
        let pause = app.buttons["Пауза"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        selectTab("Обзор", in: app)
        XCTAssertTrue(mini.isHittable)
        capture("Mini player")
        selectTab("Медиатека", in: app)
        XCTAssertTrue(listen.isHittable)
        mini.tap()
        let title = app.staticTexts["player.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Первый свет")
        capture("Player")
        app.buttons["player.queue"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Между нами")).firstMatch.waitForExistence(timeout: 10))
        capture("Queue")
    }

    #else
    @MainActor func testCatalystAlbumAndTransport() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let albums = app.buttons["mac.sidebar.albums"]
        XCTAssertTrue(albums.waitForExistence(timeout: 20))
        albums.click()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: albums)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10))
        let play = app.buttons["Слушать"]
        for _ in 0..<2 where !play.exists {
            album.click()
            _ = play.waitForExistence(timeout: 5)
        }
        if !play.exists {
            let screen = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            screen.name = "Catalyst navigation"
            screen.lifetime = .keepAlways
            add(screen)
            XCTFail(app.debugDescription)
            return
        }
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.click()
        let transport = app.buttons["player.open"]
        XCTAssertTrue(transport.isEnabled)
        let pause = app.buttons["player.toggle"]
        if pause.label == "Пауза" { pause.click() }
        let albumShot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        albumShot.name = "Catalyst Album"
        albumShot.lifetime = .keepAlways
        add(albumShot)
        app.buttons["mac.queue"].click()
        XCTAssertTrue(app.buttons["Готово"].waitForExistence(timeout: 8))
        XCTAssertTrue(play.isHittable)
        let side = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        side.name = "Catalyst album and queue"; side.lifetime = .keepAlways; add(side)
        app.buttons["Готово"].click()
        transport.click()
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["player.title"].label, "Первый свет")
        let record = app.buttons["player.record"]
        let cover = app.buttons["player.cover"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders["player.waveform"].waitForExistence(timeout: 8))
        cover.click()
        XCTAssertTrue(cover.isSelected)
        record.click()
        let full = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        full.name = "Catalyst Player"
        full.lifetime = .keepAlways
        add(full)
        let queueButton = app.buttons["player.queue"]
        XCTAssertTrue(queueButton.waitForExistence(timeout: 10))
        queueButton.click()
        XCTAssertTrue(app.buttons["Готово"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Между нами")).firstMatch.waitForExistence(timeout: 10))
        let queue = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        queue.name = "Catalyst Queue"
        queue.lifetime = .keepAlways
        add(queue)
    }
    #endif

    @MainActor func testDemoNavigationAndSearch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-library.category", "Альбомы", "-AppleLanguages", "(ru)"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Недавно добавлено"].waitForExistence(timeout: 30))
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        album.tap()
        XCTAssertTrue(app.buttons["Слушать"].waitForExistence(timeout: 5))
        app.buttons["Слушать"].tap()
        XCTAssertTrue(app.buttons["Пауза"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["Воспроизведение"].exists)
        app.buttons["Пауза"].tap()
        selectTab("Поиск", in: app)
        let search = app.descendants(matching: .any)["search.field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        // Поле должно быть видно сразу, а не только после того, как список потянут вниз.
        XCTAssertTrue(search.isHittable, "поле поиска спрятано")
        search.tap()
        search.typeText("Afterglow")
        XCTAssertTrue(app.staticTexts["Треки"].waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Search results"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testAlbumToolsAndTrackInformation() throws {
        let app = XCUIApplication()
        let server = "http://127.0.0.1:4533/track-tools-" + UUID().uuidString
        app.launchArguments = ["--connect", server, "test", "demo", "-AppleLanguages", "(ru)", "-library.category", "Альбомы"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Недавно добавлено"].waitForExistence(timeout: 25))
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        if app.buttons["Закрыть"].firstMatch.exists { app.buttons["Закрыть"].firstMatch.tap() }
        let options = app.buttons["album.options"]
        for _ in 0..<3 where !options.exists {
            album.press(forDuration: 0.15)
            _ = options.waitForExistence(timeout: 3)
        }
        options.tap()
        let filter = app.textFields["album.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        for _ in 0..<3 where !filter.isHittable { app.swipeUp() }
        app.swipeUp()
        for _ in 0..<3 where !app.keyboards.firstMatch.exists {
            filter.press(forDuration: 0.15)
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        }
        filter.typeText("трек 3\n")
        let third = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 3")).firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 1")).firstMatch.exists)
        let keyboardHidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardHidden], timeout: 5), .completed)
        for _ in 0..<3 where !app.buttons["Выбрать все"].exists {
            app.buttons["Выбрать"].press(forDuration: 0.15)
            _ = app.buttons["Выбрать все"].waitForExistence(timeout: 3)
        }
        app.buttons["Выбрать все"].press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["Выбрано: 1"].waitForExistence(timeout: 5))
        app.swipeUp()
        let checkbox = app.buttons["album.selection.t2"]
        XCTAssertTrue(checkbox.waitForExistence(timeout: 5))
        checkbox.press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["Выбрано: 0"].waitForExistence(timeout: 5))
        app.buttons["Выбрать все"].press(forDuration: 0.15)
        let listAttachment = XCTAttachment(screenshot: app.screenshot()); listAttachment.name = "Filtered album selection"; listAttachment.lifetime = .keepAlways; add(listAttachment)
        app.buttons["Готово"].firstMatch.press(forDuration: 0.15)
        third.press(forDuration: 0.15)
        let open = app.buttons["player.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.press(forDuration: 0.15)
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["player.title"].label, "Тестовый трек 3")
        if app.buttons["player.toggle"].label == "Пауза" { app.buttons["player.toggle"].press(forDuration: 0.15) }
        app.buttons["player.more"].press(forDuration: 0.15)
        app.buttons["Информация о треке"].press(forDuration: 0.15)
        XCTAssertTrue(app.staticTexts["Длительность в каталоге"].waitForExistence(timeout: 5))
        let formatShown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "WAV", "WAV")).firstMatch
        if !formatShown.exists { print("TRACK_INFORMATION_TREE " + app.debugDescription) }
        XCTAssertTrue(formatShown.exists)
        app.buttons["Скопировать диагностику"].press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["Скопировано"].exists)
        let infoAttachment = XCTAttachment(screenshot: app.screenshot()); infoAttachment.name = "Track information"; infoAttachment.lifetime = .keepAlways; add(infoAttachment)
        app.buttons["Перескачать и перезапустить"].press(forDuration: 0.15)
        XCTAssertTrue(app.staticTexts["Загрузка обновлена"].waitForExistence(timeout: 20))
        app.buttons["player.more"].press(forDuration: 0.15)
        app.buttons["Информация о треке"].press(forDuration: 0.15)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Скачанная копия", "Скачанная копия")).firstMatch.waitForExistence(timeout: 5))
        let fault = URL(string: "http://127.0.0.1:4533/fail-next-stream?id=t2")!
        let ready = expectation(description: "Mock stream failure configured")
        URLSession.shared.dataTask(with: fault) { _, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { ready.fulfill() }
        }.resume()
        wait(for: [ready], timeout: 5)
        app.buttons["Перескачать и перезапустить"].press(forDuration: 0.15)
        XCTAssertTrue(app.staticTexts["Не удалось обновить загрузку. Старая копия сохранена."].waitForExistence(timeout: 15))
        app.buttons["Понятно"].press(forDuration: 0.15)
        app.buttons["player.more"].press(forDuration: 0.15)
        app.buttons["Информация о треке"].press(forDuration: 0.15)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Скачанная копия", "Скачанная копия")).firstMatch.waitForExistence(timeout: 5))
    }

    /// Без mock-сервера: настоящие аудиоресурсы из Release-сборки должны играть на чистой установке.
    /// NOCTURNE_TEST_AUDIO_SERVER — мок с треками по 180 секунд, чтобы они не закончились в открытых настройках.
    @MainActor func testTrackOutputRecoveryKeepsTrackAndPosition() async throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        guard let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_AUDIO_SERVER"] else { throw XCTSkip("Для проверки выхода нужен mock_navidrome.py 180") }
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server + "/output-" + UUID().uuidString, "test", "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-playback.speed", "1", "-playback.fade", "0", "-appearance.playerRecord", "NO",
                               "-downloads.prepareQueue", "NO", "-downloads.autoFavorites", "NO"]
        app.launch()
        func mark(_ phase: String) {
            print("NOCTURNE_AUDIO_QA \(Date().timeIntervalSince1970) \(phase)")
        }
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch
        let listen = app.buttons["Слушать"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 20))
        let albumSummary = app.staticTexts["album.summary"]
        for _ in 0..<2 where !albumSummary.exists { album.tap(); _ = albumSummary.waitForExistence(timeout: 5) }
        XCTAssertTrue(albumSummary.exists, app.debugDescription)
        XCTAssertTrue(listen.exists)
        listen.tap()
        let mini = app.buttons["player.open"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        let title = app.staticTexts["player.title"], elapsed = app.staticTexts["player.elapsed"]
        func openPlayer() {
            for _ in 0..<3 where !title.exists {
                if app.buttons["Закрыть"].firstMatch.exists { app.buttons["Закрыть"].firstMatch.tap() }
                mini.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.5)).tap()
                _ = title.waitForExistence(timeout: 4)
            }
            XCTAssertTrue(title.exists, app.debugDescription)
        }
        func openActions() {
            let sheet = app.navigationBars["Действия с треком"]
            for _ in 0..<3 where !sheet.exists {
                app.buttons["player.more"].tap()
                _ = sheet.waitForExistence(timeout: 3)
            }
            XCTAssertTrue(sheet.exists, app.debugDescription)
        }
        openPlayer()
        openActions()
        let info = app.buttons["Информация о треке"].firstMatch
        XCTAssertTrue(info.waitForExistence(timeout: 8))
        info.tap()
        XCTAssertTrue(app.navigationBars["Информация о треке"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["track.restore-output"].exists)
        app.buttons["Готово"].firstMatch.tap()
        let toggle = app.buttons["player.toggle"]
        func position() -> Int {
            elapsed.label.split(separator: ":").compactMap { Int($0) }.reduce(0) { $0 * 60 + $1 }
        }
        func waitForPlayback() {
            let start = position()
            let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in position() > start + 1 }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed)
        }
        func restore() {
            openActions()
            let action = app.buttons["Пропал звук"].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 8))
            action.tap()
            XCTAssertTrue(action.waitForNonExistence(timeout: 5))
            XCTAssertTrue(toggle.waitForExistence(timeout: 6))
        }
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        for index in 1...3 {
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Тестовый трек \(index)"), object: title)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
            waitForPlayback()
            mark("track-\(index)")
            if index < 3 { app.buttons["player.next"].press(forDuration: 0.15) }
        }
        let original = title.label
        let before = position()
        restore()
        mark("restored-playing")
        openActions()
        let report = app.buttons["Скопировать отчёт о звуке"].firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 6))
        report.tap()
        XCTAssertTrue(report.waitForNonExistence(timeout: 5))
        XCTAssertEqual(title.label, original)
        XCTAssertGreaterThanOrEqual(position(), max(0, before - 1))
        waitForPlayback()
        toggle.tap()
        let paused = position()
        restore()
        mark("restored-paused")
        XCTAssertEqual(toggle.label, "Воспроизвести")
        XCTAssertEqual(title.label, original)
        XCTAssertEqual(position(), paused, accuracy: 1)
        toggle.tap()
        waitForPlayback()
        mark("resumed")
        app.buttons["Свернуть плеер"].tap()
        let gear = app.buttons["Настройки"].firstMatch
        if !gear.waitForExistence(timeout: 3), albumSummary.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertTrue(gear.waitForExistence(timeout: 8))
        gear.tap()
        let chapters = app.buttons["settings.sections"]
        XCTAssertTrue(chapters.waitForExistence(timeout: 8))
        chapters.tap()
        app.buttons["Серверы"].firstMatch.tap()
        app.buttons["Проверить подключение"].tap()
        let connectionResult = app.staticTexts["settings.connection-result"]
        XCTAssertTrue(connectionResult.waitForExistence(timeout: 8))
        XCTAssertEqual(connectionResult.label, "Navidrome отвечает. Вход выполнен.")
        app.navigationBars.buttons.firstMatch.tap()
        chapters.tap()
        app.buttons["Звук"].firstMatch.tap()
        app.buttons["settings.equalizer"].tap()
        let enabled = app.switches["eq.enabled"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 8))
        func changeEQ(to expected: String) {
            // AX выделяет всю строку. Центр самого переключателя находится левее её правого поля.
            let control = enabled.coordinate(withNormalizedOffset: .init(dx: 1, dy: 0.5)).withOffset(.init(dx: -45, dy: 0))
            for _ in 0..<2 where (enabled.value as? String) != expected {
                control.press(forDuration: 0.15)
                let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: enabled)
                if XCTWaiter.wait(for: [changed], timeout: 4) == .completed { break }
            }
            XCTAssertEqual(enabled.value as? String, expected)
        }
        let wasOn = enabled.value as? String == "1"
        // Два переключения возвращают выделенному симулятору исходный режим.
        for value in [!wasOn, wasOn] {
            mark(value ? "begin-eq-on" : "begin-eq-off")
            changeEQ(to: value ? "1" : "0")
            mark(value ? "eq-on" : "eq-off")
            // Замер захватывает несколько полусекундных окон уже установившегося звука.
            try await Task.sleep(for: .seconds(3))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = value ? "Equalizer on" : "Equalizer off"
            shot.lifetime = .keepAlways
            add(shot)
        }
        for _ in 0..<2 { app.navigationBars.buttons.element(boundBy: 0).tap() }
        app.buttons["Готово"].firstMatch.tap()
        openPlayer()
        XCTAssertEqual(title.label, original)
        waitForPlayback()
        mark("after-eq-playing")
        toggle.tap()
    }

    @MainActor func testDemoAudioPlayback() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-library.startMode", "welcome", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let demo = app.buttons["welcome.demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        demo.press(forDuration: 0.15)
        XCTAssertTrue(app.staticTexts["Недавно добавлено"].waitForExistence(timeout: 15), "Один тап должен открыть демомедиатеку")
        selectTab("Медиатека", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Параллели")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        let play = app.buttons["Слушать"]
        album.press(forDuration: 0.15)
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.press(forDuration: 0.15)
        let open = app.buttons["player.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.press(forDuration: 0.15)
        let elapsed = app.staticTexts["player.elapsed"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 10))
        func waitForAudio() {
            let advancing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard let label = elapsed.label.split(separator: ":").last, let seconds = Int(label) else { return false }
                return seconds >= 1
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 10), .completed, "AVPlayer не продвигается")
            XCTAssertFalse(app.alerts["Воспроизведение"].exists)
        }
        for title in ["Первый свет", "Между нами", "Тишина", "Afterglow", "Остаться"] {
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", title), object: app.staticTexts["player.title"])
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
            waitForAudio()
            if title == "Первый свет" {
                app.buttons["player.toggle"].press(forDuration: 0.15)
                XCTAssertEqual(app.buttons["player.toggle"].label, "Воспроизвести")
                let paused = elapsed.label
                let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", paused), object: elapsed)
                moved.isInverted = true
                XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 2), .completed)
                app.buttons["player.toggle"].press(forDuration: 0.15)
                let resumed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", paused), object: elapsed)
                XCTAssertEqual(XCTWaiter.wait(for: [resumed], timeout: 5), .completed)
                // Проверяем автоматический переход в конце файла, а не только реакцию кнопки Next.
                app.sliders["Позиция воспроизведения"].adjust(toNormalizedSliderPosition: 0.95)
            } else if title != "Остаться" {
                app.buttons["player.next"].press(forDuration: 0.15)
            }
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Bundled demo audio playing"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testConnectionScreen() throws {
        let app = XCUIApplication()
        let locale = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchArguments = locale + ["-library.startMode", "welcome"]
        app.launch()
        let server = app.buttons["welcome.server"]
        XCTAssertTrue(server.waitForExistence(timeout: 12))
        let welcome = XCTAttachment(screenshot: app.screenshot())
        welcome.name = "Welcome – server sign-in"
        welcome.lifetime = .keepAlways
        add(welcome)
        server.tap()
        XCTAssertTrue(app.buttons["Подключиться"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["Подключиться"].isEnabled)
        XCTAssertTrue(app.secureTextFields.firstMatch.exists)
        app.buttons["Закрыть"].tap()
        app.buttons["welcome.demo"].tap()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        app.terminate()
        app.launchArguments = locale
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        XCTAssertTrue(app.staticTexts["Демоверсия"].waitForExistence(timeout: 8))
        app.buttons["settings.exit-demo"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        XCTAssertTrue(app.staticTexts["Только на устройстве"].waitForExistence(timeout: 8))
    }

    /// Обычный вход из Release-сборки: аргумент --connect обходит форму и не проверяет путь ревьюера.
    @MainActor func testAppReviewServerLoginAndPlayback() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["REVIEW_SERVER_URL"],
              let username = environment["REVIEW_USERNAME"],
              let password = environment["REVIEW_PASSWORD"] else {
            throw XCTSkip("Тестовый доступ задаётся в защищённом xctestrun вне репозитория")
        }
        let passwordPrompt = addUIInterruptionMonitor(withDescription: "Save password") { alert in
            for title in ["Not Now", "Not now", "Не сейчас"] {
                let button = alert.buttons[title]
                if button.exists { button.press(forDuration: 0.15); return true }
            }
            return false
        }
        defer { removeUIInterruptionMonitor(passwordPrompt) }
        let app = XCUIApplication()
        let locale = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments = locale + ["-library.startMode", "welcome"]
        app.launch()
        app.buttons["welcome.server"].press(forDuration: 0.15)
        let address = app.textFields["https://music.example.com"]
        XCTAssertTrue(address.waitForExistence(timeout: 20))
        address.press(forDuration: 0.15); address.typeText(server)
        let login = app.textFields["Username"]
        XCTAssertTrue(login.exists)
        login.press(forDuration: 0.15); login.typeText(username)
        let secret = app.secureTextFields.firstMatch
        secret.press(forDuration: 0.15); secret.typeText(password)
        app.buttons["Connect"].press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 45))
        // На iPadOS 27 сохранение пароля показывается удалённым системным view, а не UIAlert.
        let later = app.buttons.matching(NSPredicate(format: "label IN %@", ["Not Now", "Not now", "Не сейчас"] as NSArray)).firstMatch
        if later.waitForExistence(timeout: 10) { later.press(forDuration: 0.15) }
        app.terminate()
        app.launchArguments = locale
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["welcome.device"].exists)
        selectTab("Library", in: app)
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Parallels")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 45))
        album.press(forDuration: 0.15)
        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        play.press(forDuration: 0.15)
        let open = app.buttons["player.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.press(forDuration: 0.15)
        let elapsed = app.staticTexts["player.elapsed"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 10))
        let advancing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let text = elapsed.label.split(separator: ":").last, let seconds = Int(text) else { return false }
            return seconds >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 20), .completed)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "App Review server playback"
        attachment.lifetime = .keepAlways
        add(attachment)
        // Последнее отключение возвращает к своей музыке даже после перезапуска.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        app.buttons["Settings"].press(forDuration: 0.15)
        let disconnect = app.buttons["Disconnect current server"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 10))
        disconnect.press(forDuration: 0.15)
        app.buttons["Disconnect"].press(forDuration: 0.15)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings.connect-server"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["settings.active-server"].exists)
    }

    @MainActor func testWebSongStreamsThenPlaysSameFavoriteWithoutNetwork() async throws {
        let run = UUID().uuidString.prefix(8).lowercased()
        let title = "Session-" + run
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let path = "/web-import-fixture?page=files&run=" + run
        let app = openBrowserFixture(path, device: true)
        tapBrowserFixtureLink(4, in: app)
        let play = app.buttons["web.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["web.queue"].exists)
        play.tap()
        XCTAssertTrue(play.waitForNonExistence(timeout: 25), app.debugDescription)
        app.buttons["Готово"].firstMatch.tap()
        let mini = app.buttons["player.open"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        XCTAssertTrue(app.staticTexts["player.duration"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["player.title"].label, title)
        XCTAssertNotEqual(app.staticTexts["player.duration"].label, "0:00")
        app.buttons["В избранное"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Убрать из избранного"].waitForExistence(timeout: 6))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 12))
        let ready = app.textFields.matching(NSPredicate(format: "value ENDSWITH '#ready'")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        tapBrowserFixtureLink(4, in: app)
        let download = app.buttons["web.download"]
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        download.tap()
        let completed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Скачано на ' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 15), app.debugDescription)
        app.terminate()
        var stop = URLRequest(url: URL(string: server + "/__test/offline/web-source-" + run)!)
        stop.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: stop)
        let (_, offline) = try await URLSession.shared.data(from: URL(string: server + "/web-source-" + run + "/" + title + ".wav")!)
        XCTAssertEqual((offline as? HTTPURLResponse)?.statusCode, 503)
        app.launchArguments = ["-library.startMode", "device", "-AppleLanguages", "(ru)"]
        app.launch()
        selectTab("Поиск", in: app)
        let search = app.descendants(matching: .any)["search.field"].firstMatch
        search.tap(); search.typeText(title)
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", title))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 1)
        rows.firstMatch.tap()
        mini.tap()
        XCTAssertTrue(app.buttons["Убрать из избранного"].waitForExistence(timeout: 10))
        let advancing = app.staticTexts.matching(NSPredicate(format: "identifier == 'player.elapsed' AND label MATCHES '0:0[1-9]'")).firstMatch
        XCTAssertTrue(advancing.waitForExistence(timeout: 15))
    }

    /// Regression: theme colours were closures isolated to the main actor and crashed when
    /// SwiftUI resolved them on its background render thread (tapping shuffle/repeat on device).
    @MainActor func testThemeColorsResolveOffMainThread() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--check-threading"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Недавно добавлено"].waitForExistence(timeout: 30))
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground, "resolving theme colours off the main thread must not crash the app")
    }

    /// Живая проверка против mock-сервера с короткими треками (`mock_navidrome.py 8`, нужен запущенный):
    /// после последнего трека альбома играет похожий, а скорость меняется из полноэкранного плеера.
    /// Без сервера тест пропускается.
    @MainActor func testEndlessPlaybackAndSpeedAgainstMockServer() throws {
        let probe = URL(string: "http://127.0.0.1:4533/radio")!
        guard (try? Data(contentsOf: probe)) != nil else { throw XCTSkip("mock-сервер не запущен") }
        let app = XCUIApplication()
        app.launchArguments = ["--connect", "http://127.0.0.1:4533", "test", "demo"]
        app.launch()
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 30))
        let last = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Тестовый трек 3")).firstMatch
        // Пока главная дорисовывает карусели, первый тап может не дойти — как с вкладками выше.
        for _ in 0..<3 where !last.exists {
            album.tap()
            _ = last.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(last.exists, "страница альбома не открылась")
        let mini = app.buttons["player.open"]
        for _ in 0..<3 {
            last.tap()
            let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Тестовый трек 3"), object: mini)
            if XCTWaiter.wait(for: [started], timeout: 3) == .completed { break }
        }
        XCTAssertTrue(mini.label.contains("Тестовый трек 3"), "нажатие не запустило выбранный серверный трек")
        // Трек 8 секунд, потом очередь кончается — должен заиграть похожий, которого не было в альбоме.
        let similar = app.staticTexts["Похожий трек"]
        XCTAssertTrue(similar.waitForExistence(timeout: 30), "после конца альбома не заиграла похожая музыка")
        similar.tap()
        let speed = app.buttons["Скорость воспроизведения"]
        XCTAssertTrue(speed.waitForExistence(timeout: 10))
        speed.tap()
        app.buttons["1,5×"].tap()
        XCTAssertTrue(app.buttons["Скорость воспроизведения"].staticTexts["1,5×"].waitForExistence(timeout: 5) || speed.label.contains("1,5"))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Endless + speed"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    @MainActor func testOfflinePreparationSettingSurvivesRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo"]
        func openSetting() -> XCUIElement {
            let settings = app.buttons["Настройки"]
            XCTAssertTrue(settings.waitForExistence(timeout: 20))
            let sections = app.buttons["settings.sections"]
            for _ in 0..<2 where !sections.exists {
                settings.tap()
                _ = sections.waitForExistence(timeout: 6)
            }
            XCTAssertTrue(sections.exists)
            sections.tap()
            app.buttons["Загрузки"].firstMatch.tap()
            let toggle = app.switches["Готовить очередь для офлайна"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 8))
            for _ in 0..<8 {
                if toggle.exists && toggle.isHittable && toggle.frame.maxY < app.frame.maxY - 80 { break }
                app.swipeUp()
            }
            XCTAssertTrue(toggle.exists)
            return toggle
        }
        func setToggle(_ toggle: XCUIElement, to expected: String) {
            let target = NSPredicate(format: "value == %@", expected)
            for _ in 0..<2 where !target.evaluate(with: toggle) {
                let right = toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                right.withOffset(CGVector(dx: -22, dy: 0)).tap()
                let updated = XCTNSPredicateExpectation(predicate: target, object: toggle)
                if XCTWaiter.wait(for: [updated], timeout: 4) == .completed { break }
            }
            XCTAssertEqual(toggle.value as? String, expected)
        }
        app.launch()
        let toggle = openSetting()
        let initial = toggle.value as? String
        let expected = initial == "1" ? "0" : "1"
        setToggle(toggle, to: expected)
        let changed = toggle.value as? String
        XCTAssertNotEqual(initial, changed)
        app.terminate()
        app.launch()
        let restored = openSetting()
        XCTAssertEqual(restored.value as? String, changed)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Offline preparation settings"
        attachment.lifetime = .keepAlways
        add(attachment)
        // Возвращаем настройку выделенного симулятора к исходному значению.
        setToggle(restored, to: initial ?? "0")
    }

    #if !targetEnvironment(macCatalyst)
    @MainActor func testMiniPlayerAfterDismissingPlayer() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "--demo-player", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let collapse = app.buttons["Свернуть плеер"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 20))
        collapse.tap()
        let open = app.buttons["player.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertTrue(open.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Mini player after collapse"
        attachment.lifetime = .keepAlways
        add(attachment)
        open.tap()
        XCTAssertTrue(app.staticTexts["player.title"].waitForExistence(timeout: 10))
    }

    @MainActor func testRecentAlbumsRefreshRetainsTimestampAndIsolatesAccounts() async throws {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let route = "library-refresh-" + UUID().uuidString
        let app = XCUIApplication()
        func launch(user: String) {
            app.launchArguments = ["--connect", server + "/" + route, user, "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
                                   "-library.category", "Альбомы", "-library.albumSort", "newest"]
            app.launch()
        }
        func setServer(_ mode: String) async throws {
            var request = URLRequest(url: URL(string: server + "/__test/" + mode + "/" + route)!)
            request.httpMethod = "POST"
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
        let status = app.staticTexts["library.refresh.status"]
        func waitForStatus(_ prefix: String) {
            let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label BEGINSWITH %@", prefix), object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 20), .completed, app.debugDescription)
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        launch(user: "test")
        waitForStatus("Обновлено ")
        app.buttons["home.library"].tap()
        waitForStatus("Обновлено ")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch.exists)
        selectTab("Медиатека", in: app)
        waitForStatus("Обновлено ")
        let checked = String(status.label.dropFirst("Обновлено ".count))
        capture("Recently added albums online")
        try await setServer("album-offline")
        app.buttons["library.refresh.action"].tap()
        waitForStatus("Не удалось обновить медиатеку")
        XCTAssertTrue(status.label.contains("Сохранённая версия от " + checked))
        try await setServer("offline")
        app.buttons["library.refresh.action"].tap()
        waitForStatus("Нет связи с сервером")
        XCTAssertTrue(status.label.contains("Сохранённая версия от " + checked))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch.exists)
        capture("Recently added albums offline")
        app.terminate()
        launch(user: "test")
        waitForStatus("Нет связи с сервером")
        XCTAssertTrue(status.label.contains(checked))
        app.terminate()
        launch(user: "another")
        waitForStatus("Нет связи с сервером")
        XCTAssertTrue(status.label.contains("Нет сохранённой медиатеки"))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch.exists)
        try await setServer("online")
        app.buttons["library.refresh.action"].tap()
        waitForStatus("Обновлено ")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mock Album")).firstMatch.exists)
    }
    #endif

    @MainActor func testAppearanceStudioSavesAndRestoresStyle() {
        let app = XCUIApplication()
        app.launchEnvironment["NOCTURNE_TEST_STYLE"] = UUID().uuidString
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]

        func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

        func activate(_ item: XCUIElement) {
            XCTAssertTrue(item.waitForExistence(timeout: 12), item.debugDescription)
            #if targetEnvironment(macCatalyst)
            item.click()
            #else
            item.tap()
            #endif
        }

        func capture(_ name: String) {
            let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            item.name = name
            item.lifetime = .keepAlways
            add(item)
        }

        func assertPreviewColor(_ hex: UInt32) {
            let item = element("appearance.preview")
            XCTAssertTrue(item.waitForExistence(timeout: 8))
            let expected = [Int(hex >> 16), Int((hex >> 8) & 255), Int(hex & 255)]
            var actual: [Int] = []
            let deadline = Date().addingTimeInterval(6)
            repeat {
                if let shot = item.screenshot().image.cgImage {
                    let rect = CGRect(x: CGFloat(shot.width) * 0.88, y: CGFloat(shot.height) * 0.10, width: 3, height: 3).integral
                    if let region = shot.cropping(to: rect) {
                        var pixel = [UInt8](repeating: 0, count: 4)
                        pixel.withUnsafeMutableBytes { raw in
                            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                                  let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                          bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                            else { return }
                            context.draw(region, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                        }
                        actual = pixel.prefix(3).map(Int.init)
                        if zip(actual, expected).allSatisfy({ abs($0 - $1) <= 12 }) { return }
                    }
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            } while Date() < deadline
            XCTFail("Preview RGB \(actual) differs from \(expected)")
        }

        func open() {
            app.launch()
            #if targetEnvironment(macCatalyst)
            activate(app.buttons["mac.settings"])
            #else
            let settings = app.buttons["Настройки"].firstMatch
            let sections = app.buttons["settings.sections"].firstMatch
            for _ in 0..<2 where !sections.exists {
                activate(settings)
                _ = sections.waitForExistence(timeout: 6)
            }
            XCTAssertTrue(sections.exists, app.debugDescription)
            #endif
            activate(element("settings.appearance"))
            XCTAssertTrue(element("appearance.preview").waitForExistence(timeout: 12))
        }

        func selectMenu(_ id: String, _ option: String) {
            activate(element(id))
            #if targetEnvironment(macCatalyst)
            activate(app.menuItems[option].firstMatch)
            #else
            activate(app.buttons[option].firstMatch)
            #endif
        }

        func jump(_ title: String) { selectMenu("appearance.sections", title) }
        func choose(_ id: String) {
            let choice = app.buttons[id].firstMatch
            activate(choice)
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: choice)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 8), .completed, choice.debugDescription)
        }

        open()
        choose("appearance.palette.midnight")
        activate(element("appearance.contrast"))
        jump("Акцентный цвет")
        choose("appearance.accent.lagoon")
        jump("Мой стиль")
        activate(element("appearance.save"))
        XCTAssertTrue(element("appearance.saved-summary").waitForExistence(timeout: 8))

        jump("Палитра интерфейса")
        choose("appearance.palette.plum")
        selectMenu("appearance.theme", "Светлая")
        jump("Акцентный цвет")
        choose("appearance.accent.orchid")
        jump("Палитра интерфейса")
        assertPreviewColor(0xF2E8F2)
        capture("Appearance plum light")

        app.terminate()
        open()
        XCTAssertTrue(app.buttons["appearance.palette.plum"].isSelected)
        jump("Мой стиль")
        activate(element("appearance.apply"))
        jump("Палитра интерфейса")
        let midnight = app.buttons["appearance.palette.midnight"].firstMatch
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: midnight)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 8), .completed)
        assertPreviewColor(0x151E35)
        capture("Appearance midnight restored")
        jump("Акцентный цвет")
        XCTAssertTrue(app.buttons["appearance.accent.lagoon"].isSelected)
        choose("appearance.accent.cover")
        choose("appearance.accent.custom")
        XCTAssertTrue(element("appearance.custom.picker").waitForExistence(timeout: 8))
        #if !targetEnvironment(macCatalyst)
        activate(element("appearance.sections"))
        let icons = app.buttons["Иконка приложения"].firstMatch
        if icons.exists {
            activate(icons)
            for icon in ["default", "AppIcon-Dawn", "AppIcon-Mint", "AppIcon-Mono", "AppIcon-Light"] {
                XCTAssertTrue(element("appearance.icon." + icon).waitForExistence(timeout: 8))
            }
            capture("Appearance icons")
        } else {
            activate(app.buttons["Медиатека"].firstMatch)
        }
        #endif
        jump("Медиатека")
        activate(element("appearance.home-sections"))
        XCTAssertTrue(element("appearance.home.recentlyAdded").waitForExistence(timeout: 8))
        capture("Appearance home sections")
    }

    #if targetEnvironment(macCatalyst)
    @MainActor func testCatalystDeepSettingsMenus() {
        let app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        func group(_ name: String) {
            app.launch()
            let settings = app.buttons["mac.settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15))
            settings.click()
            let row = app.buttons["settings.group." + name].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 12), app.debugDescription)
            row.click()
        }
        group("Звук")
        let equalizer = app.buttons["Эквалайзер"].firstMatch
        XCTAssertTrue(equalizer.waitForExistence(timeout: 10))
        equalizer.click()
        XCTAssertTrue(app.descendants(matching: .any)["eq.enabled"].firstMatch.waitForExistence(timeout: 10))
        app.terminate()
        group("Серверы")
        let connect = app.buttons["settings.connect-server"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        connect.click()
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 10))
        app.buttons["Закрыть"].firstMatch.click()
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
    }
    #endif

}
