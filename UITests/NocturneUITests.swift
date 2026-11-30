import XCTest
import CryptoKit
import UIKit

final class NocturneUITests: XCTestCase {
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
        album.tap()
        XCTAssertTrue(app.buttons["Перемешать"].waitForExistence(timeout: 10))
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
        openPlaylist()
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

    @MainActor func testOnDeviceFirstLaunchOpensFiles() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-library.onDeviceOnly", "NO"]
        app.launch()
        let open = app.buttons["Открыть файлы с устройства"]
        XCTAssertTrue(open.waitForExistence(timeout: 12))
        open.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Отмена", "Отменить", "Cancel", "Закрыть", "Close"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 12), app.debugDescription)
        cancel.tap()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        XCTAssertTrue(app.staticTexts["Только на устройстве"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Демоверсия"].exists)
    }

    @MainActor func testImportedAudioInConnectedSearch() {
        let server = ProcessInfo.processInfo.environment["NOCTURNE_TEST_SERVER"] ?? "http://127.0.0.1:4533"
        let app = XCUIApplication()
        app.launchArguments = ["--connect", server, "test", "demo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let add = app.buttons["Добавить музыку"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        app.buttons["Скачать по ссылке"].tap()
        let address = app.textFields["https://…"]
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
        XCTAssertTrue(app.buttons["player.open"].waitForExistence(timeout: 10))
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
    @MainActor func testDemoAudioPlayback() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        let demo = app.buttons["Посмотреть демоверсию"]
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
        app.launch()
        XCTAssertTrue(app.buttons["Подключиться"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Подключиться"].isEnabled)
        XCTAssertTrue(app.secureTextFields["Пароль Navidrome"].exists)
        // На первом запуске экран входа ещё перестраивается (клавиатура, поля) — нажатие может
        // потеряться, как с вкладками выше; повторяем, пока главная не появится.
        let home = app.staticTexts["Недавно добавлено"]
        for _ in 0..<3 where !home.exists {
            if app.buttons["Посмотреть демоверсию"].exists { app.buttons["Посмотреть демоверсию"].tap() }
            _ = home.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(home.exists)
        app.buttons["Настройки"].tap()
        XCTAssertTrue(app.staticTexts["Демоверсия"].waitForExistence(timeout: 30))
        // Лист настроек ещё выезжает — нажатие может прийтись на анимацию; повторяем, как выше.
        let address = app.textFields["https://music.example.com"]
        for _ in 0..<3 where !address.exists {
            if app.buttons["Подключить Navidrome"].exists { app.buttons["Подключить Navidrome"].tap() }
            _ = address.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(address.exists)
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
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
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
        // Удаляем только добавленный тестом локальный вход, чтобы следующие тесты начинались с формы.
        app.buttons["Minimise player"].press(forDuration: 0.15)
        selectTab("Home", in: app)
        app.buttons["Settings"].press(forDuration: 0.15)
        let disconnect = app.buttons["Disconnect current server"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 10))
        disconnect.press(forDuration: 0.15)
        app.buttons["Disconnect"].press(forDuration: 0.15)
        XCTAssertTrue(address.waitForExistence(timeout: 15))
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
            settings.tap()
            let toggle = app.switches["Готовить очередь для офлайна"]
            for _ in 0..<8 {
                if toggle.exists && toggle.isHittable && toggle.frame.maxY < app.frame.maxY - 80 { break }
                app.swipeUp()
            }
            XCTAssertTrue(toggle.exists)
            return toggle
        }
        app.launch()
        let toggle = openSetting()
        let initial = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let expected = initial == "1" ? "0" : "1"
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 5), .completed)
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
        restored.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let reverted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", initial ?? "0"), object: restored)
        XCTAssertEqual(XCTWaiter.wait(for: [reverted], timeout: 5), .completed)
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

}
