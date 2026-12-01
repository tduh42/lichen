import XCTest

/// The base of lichen's UI tests: the app launched as a test needs it (the demo network by
/// default), in the language and appearance the run asks for, and ways to wait for what a
/// user waits for. Test methods are named after the scenarios of docs/testing.md.
///
/// The run's environment (`xcodebuild` passes `TEST_RUNNER_<NAME>` to the runner as `<NAME>`;
/// `scripts/ui-tests-ios.sh` sets them):
/// - `LICHEN_LANG=fr`: the app in French, else English;
/// - `LICHEN_DARK=1`: the app in dark mode, else light;
/// - `LICHEN_FRESH_SIMULATOR=1`: the simulator has just had its first boot (`--warm`, CI): the
///   notification permission is answered and the keyboard shown once before the first test
///   (`FreshSimulator`).
///
/// Every launch brings the demo's script 20 s sooner (`-demoSkip 20`) and runs it 4 times
/// faster than the wall clock (`-demoSpeed 4`): Camille's first message comes about 5 s in.
/// What Lucie and Marc send with the stock app always reaches the radio (`-plainHeard`).
class LichenUITest: RunnerTestCase {
    private(set) var app = XCUIApplication()

    static var french: Bool { ProcessInfo.processInfo.environment["LICHEN_LANG"] == "fr" }
    static var dark: Bool { ProcessInfo.processInfo.environment["LICHEN_DARK"] == "1" }
    var french: Bool { Self.french }

    /// How long the demo's first events take, with `-demoSkip 20`, and some margin.
    static let camilleTimeout: TimeInterval = 60

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        FreshSimulator.prepareOnce(self)
        // The notification permission, asked once per install, whenever it shows.
        addUIInterruptionMonitor(withDescription: "permission") { alert in
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Autoriser", "OK"])).firstMatch
            guard allow.exists else { return false }
            allow.tap()
            return true
        }
    }

    // MARK: Launching

    /// Launches the app: on the demo network unless `demo` is false, past the welcome screens
    /// unless `onboarded` is false, with `arguments` (CLAUDE.md lists them).
    @discardableResult
    func launch(_ arguments: [String] = [], demo: Bool = true, onboarded: Bool = true, skip: Int = 20,
                speed: Int = 4, fresh: Bool = true, banners: Bool = false, dark: Bool? = nil) -> XCUIApplication {
        app = XCUIApplication()
        var args = arguments
        func setting(_ key: String, _ value: String) {
            if !args.contains("-" + key) { args += ["-" + key, value] }
        }
        if demo {
            setting("demo", "YES")
            if skip > 0 { setting("demoSkip", String(skip)) }
            // The demo 4 times faster than the wall clock (D-8): Camille's first message about
            // 5 s in.
            if speed > 1 { setting("demoSpeed", String(speed)) }
            // What Lucie and Marc send with the stock app (Public's posts, Marc's texts) reaches
            // the radio, however busy the air: a flood goes once, and one lost in the busy first
            // minutes failed the tests that wait for it (MC-5, LC-2, "no message from Marc").
            setting("plainHeard", "YES")
        }
        // Nothing an earlier test left (drafts, settings) changes this one, in the demo or not;
        // a relaunch keeps what this one made.
        if fresh { setting("freshInstall", "YES") }
        if onboarded { setting("onboarded", "YES") }
        // No banner over the app unless the test looks at them: taps near the top wait behind
        // one for up to 15 s (a minute of the demo's time).
        if !banners { setting("noBanners", "YES") }
        args += french ? ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
                       : ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"]
        // What earlier runs left in the settings must not change this one.
        setting("appearance", (dark ?? Self.dark) ? "dark" : "light")
        setting("lichen.radioDetails", "NO")
        app.launchArguments = args
        app.launch()
        // Asked once per install: looked for at the run's first launch only (the interruption
        // monitor answers it when it shows later, after the welcome screens).
        if !Self.permissionLooked {
            Self.permissionLooked = true
            answerNotifications()
        }
        return app
    }

    private static var permissionLooked = false

    /// The app again, as the user opens it after it was closed: same data, same language.
    func relaunch(_ arguments: [String] = [], demo: Bool = false, onboarded: Bool = false) {
        app.terminate()
        launch(arguments, demo: demo, onboarded: onboarded || demo, skip: demo ? 20 : 0, fresh: false)
    }

    /// Taps Allow on the notification permission when it shows (once per install).
    func answerNotifications(timeout: TimeInterval = 3) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Autoriser"])).firstMatch
        if allow.waitForExistence(timeout: timeout) { allow.tap() }
    }

    // MARK: Words

    /// The app's text for `key` (its String Catalog, copied into this bundle) in the run's
    /// language, plurals included. Format keys take `%@`, `%lld` or `%u` arguments, as the app
    /// passes them.
    func tr(_ key: String, _ args: CVarArg...) -> String {
        let bundle = french ? Self.frenchBundle : Self.englishBundle
        let format = bundle?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
        return args.isEmpty ? format : String(format: format, locale: Locale(identifier: french ? "fr_FR" : "en_GB"), arguments: args)
    }

    private static let frenchBundle = bundle("fr")
    private static let englishBundle = bundle("en")

    private static func bundle(_ language: String) -> Bundle? {
        Bundle(for: LichenUITest.self).path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    // MARK: Finding

    /// Any element whose label is `label`.
    func element(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Any element whose label contains `text`.
    func containing(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// How many elements have a label containing `text` (a message shown twice counts two).
    func count(containing text: String, type: XCUIElement.ElementType = .any) -> Int {
        app.descendants(matching: type).matching(NSPredicate(format: "label CONTAINS %@", text)).count
    }

    func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// A settings-like row (a title, then its subtitle in the same label): the button whose
    /// label starts with `title`.
    func cardButton(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// A conversation's row in Messages: the button whose label starts with its name.
    func row(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    var composer: XCUIElement { app.descendants(matching: .any)["composer"] }

    /// The navigation bar's back button.
    func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// The tabs, in their order: Locate is a mode of the Map (`locateMode()`).
    enum Tab: Int { case messages, nodes, map, settings }

    func tab(_ tab: Tab) {
        app.tabBars.buttons.element(boundBy: tab.rawValue).tap()
    }

    /// The Map tab in Locate, its other mode (Positions | Locate at the top). A tap while a
    /// full-screen alert is still going away is lost (MP-6, French dark run): tapped again
    /// until Locate is the selected mode.
    func locateMode(file: StaticString = #filePath, line: UInt = #line) {
        tab(.map)
        let locate = wait(button(tr("Locate")), 10, "no Locate on the map", file: file, line: line)
        for _ in 0..<3 where !locate.isSelected {
            locate.tap()
            let deadline = Date().addingTimeInterval(3)
            while !locate.isSelected && Date() < deadline { pause(0.3) }
        }
        XCTAssertTrue(locate.isSelected, "the map is not in Locate", file: file, line: line)
    }

    // MARK: Waiting

    /// Waits for `element`, or fails with `message`.
    @discardableResult
    func wait(_ element: XCUIElement, _ timeout: TimeInterval = 10, _ message: @autoclosure () -> String = "",
              file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            let text = message()
            attachHierarchy()
            XCTFail(text.isEmpty ? "no \(element) after \(Int(timeout)) s" : text, file: file, line: line)
        }
        return element
    }

    // MARK: The demo's clock

    /// The demo's time, in seconds since it started, with `-demoClock YES` (`DemoClock.swift`).
    /// At `-demoSpeed`, the app's clock counts at most 0.25 s of the wall clock per reading, so
    /// the demo falls behind the wall clock while the app's main thread is busy (the tests' own
    /// accessibility queries, the map): a wait for one of the demo's events goes by this clock.
    func demoTime() -> Double? {
        let clock = app.descendants(matching: .any)["demoClock"]
        guard clock.exists, let value = clock.value as? String else { return nil }
        return Double(value)
    }

    /// Waits until `done` while the demo's clock runs `seconds` more, or fails with `message`
    /// and both times. Looks every 2 s of the wall clock, so that the waiting leaves the app's
    /// main thread free; gives up anyway after `seconds` of the wall clock and a minute (the
    /// demo slower than the wall clock). Needs `-demoClock YES`.
    func waitDemo(_ seconds: Double, _ message: @autoclosure () -> String, file: StaticString = #filePath,
                  line: UInt = #line, until done: () -> Bool) {
        let wallStart = Date()
        let wallEnd = wallStart.addingTimeInterval(seconds + 60)
        guard let start = demoTime() else {
            XCTFail("no demo clock: launch with -demoClock YES", file: file, line: line)
            return
        }
        var now = start
        while !done() {
            if now - start >= seconds || Date() >= wallEnd {
                attachHierarchy()
                XCTFail("\(message()) after \(Int(now - start)) s of the demo's time "
                        + "(\(Int(Date().timeIntervalSince(wallStart))) s of the wall clock)", file: file, line: line)
                return
            }
            pause(2)
            now = demoTime() ?? now
        }
    }

    /// Waits for `element` while the demo's clock runs `seconds` more (`waitDemo`).
    @discardableResult
    func waitDemo(_ element: XCUIElement, _ seconds: Double, _ message: @autoclosure () -> String,
                  file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        waitDemo(seconds, message(), file: file, line: line) { element.exists }
        return element
    }

    /// Taps `element` if it is there, without failing when the app takes it away as it is
    /// tapped (an SOS alert can go and come back a moment after): a snapshot, which does not
    /// fail when nothing matches, then a tap where it was.
    func tapIfThere(_ element: XCUIElement) {
        guard let there = try? element.snapshot() else { return }
        let f = there.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
    }

    /// The app's accessibility tree, kept with a failure.
    func attachHierarchy() {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "hierarchy"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// How many messages are `text`, whole: a bubble's label is the text, then the time
    /// (", 13:05"); its text is also exposed alone, and is not counted.
    func bubbles(_ text: String) -> Int {
        app.scrollViews.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text + ", ")).count
    }

    /// Waits for an element whose label contains `text`.
    @discardableResult
    func waitText(_ text: String, _ timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        wait(containing(text), timeout, "no “\(text)” after \(Int(timeout)) s", file: file, line: line)
    }

    /// Waits until `element` is gone.
    func waitGone(_ element: XCUIElement, _ timeout: TimeInterval = 10, _ message: @autoclosure () -> String = "",
                  file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        if XCTWaiter().wait(for: [gone], timeout: timeout) != .completed {
            let text = message()
            XCTFail(text.isEmpty ? "\(element) still there after \(Int(timeout)) s" : text, file: file, line: line)
        }
    }

    /// Waits until `element`'s label contains `text`. Polls, so that an element that goes
    /// meanwhile (a message that disappears) fails the wait instead of stalling it.
    func waitLabel(_ element: XCUIElement, contains text: String, _ timeout: TimeInterval = 10,
                   file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(timeout)
        var last = "(gone)"
        repeat {
            if element.exists {
                last = element.label
                if last.contains(text) { return }
            }
            pause(0.5)
        } while Date() < end
        attachHierarchy()
        XCTFail("“\(last)” has no “\(text)” after \(Int(timeout)) s", file: file, line: line)
    }

    /// Does nothing for `seconds`, the app running: for what must not happen meanwhile.
    func pause(_ seconds: TimeInterval) {
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "pause")], timeout: seconds)
    }

    // MARK: Doing

    /// A group of our own from Messages › New message › New group, its own screen (F-4): named,
    /// with the lichen contacts `members` ticked (alone in it without), created; its chat opens.
    func createGroup(_ name: String, members: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        button(tr("New message")).tap()
        wait(button(tr("New group")), 5, "no New group", file: file, line: line).tap()
        let field = wait(app.textFields[tr("Group name")], 5, "no group name field", file: file, line: line)
        field.tap()
        field.typeText(name)
        for m in members {
            wait(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", m)).firstMatch, 5,
                 "no \(m) to add", file: file, line: line).tap()
        }
        button(tr("Create group")).tap()
        wait(composer, 10, "the group did not open", file: file, line: line)
    }

    /// Opens the conversation `name` from Messages.
    func openChat(_ name: String, _ timeout: TimeInterval = camilleTimeout, file: StaticString = #filePath, line: UInt = #line) {
        let r = wait(row(name), timeout, "no row \(name) in \(app.buttons.allElementsBoundByIndex.map(\.label))", file: file, line: line)
        r.tap()
        wait(composer, 10, "\(name) did not open", file: file, line: line)
    }

    /// Camille's lichen chat, once her identity is known: the key button in the bar.
    var keyButton: XCUIElement {
        app.navigationBars.buttons.matching(NSPredicate(format: "label IN %@",
            [tr("Verify their key"), tr("Key verified"), tr("Their key changed: compare")])).firstMatch
    }

    /// Camille's lichen chat, once `-open Camille` opened it: her key button in the bar. If the
    /// debug switch from her MeshCore chat to her lichen one was missed (it races her first
    /// message), her row opens it, as a user would.
    func openedCamille(file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.navigationBars.firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Camille'")).firstMatch
        wait(bar, 30, "her chat did not open", file: file, line: line)
        if keyButton.waitForExistence(timeout: Self.camilleTimeout / 2) { return }
        back()
        let r = wait(row("Camille"), Self.camilleTimeout / 2, "no row for Camille", file: file, line: line)
        r.tap()
        wait(keyButton, 10, "no session with Camille", file: file, line: line)
    }

    /// A "MeshCore public key" row (F-1): its key, 64 hex digits, checked; a tap copies it
    /// ("Copied"). Returns the key.
    @discardableResult
    func checkMeshCoreKey(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> String {
        reveal(row, file: file, line: line)
        let hex = row.value as? String ?? ""
        XCTAssertNotNil(hex.range(of: "^[0-9a-f]{64}$", options: .regularExpression), "the key: \(hex)", file: file, line: line)
        row.tap()
        waitValue(row, tr("Copied"), 5, file: file, line: line)
        return hex
    }

    /// What the app pastes, read in its message search (the test runner may not read the
    /// pasteboard itself): Messages › Search, Paste, the field's text, Close.
    func pasted(file: StaticString = #filePath, line: UInt = #line) -> String {
        tab(.messages)
        button(tr("Search messages")).tap()
        let field = wait(app.textFields[tr("Search messages")], 5, "no search field", file: file, line: line)
        field.press(forDuration: 1.2)
        wait(app.menuItems.matching(NSPredicate(format: "label IN %@", ["Paste", "Coller"])).firstMatch, 5, "no Paste",
             file: file, line: line).tap()
        let text = field.value as? String ?? ""
        button(tr("Close")).tap()
        return text
    }

    /// Waits until `element`'s value is `value`.
    func waitValue(_ element: XCUIElement, _ value: String, _ timeout: TimeInterval,
                   file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while (element.value as? String) != value && Date() < deadline { pause(0.3) }
        XCTAssertEqual(element.value as? String, value, file: file, line: line)
    }

    /// The "MeshCore public key" row on screen.
    var meshcoreKey: XCUIElement { app.descendants(matching: .any)["meshcoreKey"] }

    /// Types `text` in the composer and sends it.
    func send(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        focus(composer, file: file, line: line)
        composer.typeText(text)
        let send = button(tr("Send"))
        wait(send, 5, "no Send button", file: file, line: line)
        send.tap()
    }

    /// `element`, once it stays where it is (0.7 s apart, 7 s at most): a list the demo is still
    /// reordering moves a row from under a tap, which then opens another.
    @discardableResult
    func settled(_ element: XCUIElement) -> XCUIElement {
        var at = element.frame
        for _ in 0..<10 {
            pause(0.7)
            if element.frame == at { break }
            at = element.frame
        }
        return element
    }

    /// Taps `field` until it has the keyboard, up to three times, 10 s each: on a slow runner
    /// (CI) a tap made while the app is busy can be lost, and typing then finds no focus.
    func focus(_ field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            field.tap()
            let until = Date().addingTimeInterval(10)
            while Date() < until {
                if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return }
                pause(0.5)
            }
        }
        XCTFail("no keyboard for \(field)", file: file, line: line)
    }

    /// The message that starts with `text` (a text bubble reads as one element: its text, then
    /// its time and status); not a quote of it, nor an answer quoting it.
    func message(_ text: String) -> XCUIElement {
        app.scrollViews.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// A message's text alone, `text` whole: what to long-press (the bubble's centre may be on
    /// a reaction chip or a quote).
    func textOf(_ text: String) -> XCUIElement {
        app.scrollViews.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// The bubble holding `text` with `status` (a reply's label starts with its quote).
    func bubble(_ text: String, with status: String) -> XCUIElement {
        app.scrollViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", text, status)).firstMatch
    }

    /// Long-presses a message and taps `action` in its menu. With the keyboard up, the first
    /// press may only lower it: pressed again then; a tap the menu ignores (it is still open:
    /// its Info item is there) is made again on the item's centre.
    func menu(_ element: XCUIElement, _ action: String, file: StaticString = #filePath, line: UInt = #line) {
        let item = button(action)
        for _ in 0..<2 where !item.exists {
            element.press(forDuration: 1.2)
            _ = item.waitForExistence(timeout: 3)
        }
        wait(item, 2, "no “\(action)” in the menu", file: file, line: line)
        let frame = item.frame
        item.tap()
        let open = button(tr("Info"))
        if action != tr("Info"), open.waitForExistence(timeout: 1.5), open.isHittable {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }
    }

    /// Scrolls `scroll` (the app by default) until `element` can be tapped.
    func reveal(_ element: XCUIElement, in scroll: XCUIElement? = nil, up: Bool = true,
                file: StaticString = #filePath, line: UInt = #line) {
        let target = scroll ?? app
        for _ in 0..<15 where !(element.exists && element.isHittable) {
            if up { target.swipeUp() } else { target.swipeDown() }
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) not reachable", file: file, line: line)
    }

    /// Keeps a screenshot of the screen in the results, named for the run: "fr-dark-messages".
    func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = (french ? "fr-" : "en-") + (Self.dark ? "dark-" : "") + name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

/// What a simulator just booted (`LICHEN_FRESH_SIMULATOR=1`, CI) does slowly the first time,
/// done once per run before the first test, from a launch of its own:
/// - the notification permission, asked once per install at the app's first launch past the
///   welcome screens: there it shows 2 to 6 min after that launch (the system holds it back
///   while the device settles), much later than `launch()` looks for it, and stays until
///   answered: over the app it keeps banners away, makes the accessibility audit fail ("Invalid
///   target app") and the app's termination too;
/// - the keyboard's first showing (with its tip about sliding to type), which kept the app busy
///   for 26 s after a tap on the composer: typing then found no focus.
/// On a Mac both were done long ago (`launch()` looks for the permission 3 s, once).
/// Once per run: a test that runs past its time allowance restarts the test runner, and a
/// flag in memory would have it all done again (6 min waiting for a permission already
/// answered, past the next test's allowance, and so on): a file in the runner's temporary
/// folder says it was done. The test it runs in gets the longest allowance (15 min).
enum FreshSimulator {
    private static var prepared = false
    private static let marker = FileManager.default.temporaryDirectory.appendingPathComponent("lichen-fresh-simulator-prepared")

    static func prepareOnce(_ test: XCTestCase) {
        guard !prepared else { return }
        prepared = true
        guard ProcessInfo.processInfo.environment["LICHEN_FRESH_SIMULATOR"] == "1",
              !FileManager.default.fileExists(atPath: marker.path) else { return }
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        test.executionTimeAllowance = 900
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-onboarded", "YES", "-freshInstall", "YES", "-noBanners", "YES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "Autoriser"])).firstMatch
        if allow.waitForExistence(timeout: 360) { allow.tap() }
        // The keyboard, in Messages' search field.
        let search = app.buttons["magnifyingglass"]
        if search.waitForExistence(timeout: 20) {
            search.tap()
            let field = app.textFields.firstMatch
            if field.waitForExistence(timeout: 20) {
                field.tap()
                if app.keyboards.firstMatch.waitForExistence(timeout: 60) {
                    let tip = app.buttons.matching(NSPredicate(format: "label IN %@", ["Continue", "Continuer"])).firstMatch
                    if tip.waitForExistence(timeout: 5) { tip.tap() }
                    field.typeText("a")
                }
            }
        }
        app.terminate()
    }
}
