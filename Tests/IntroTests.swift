import XCTest
@testable import SmartNotch

final class IntroFlowTests: XCTestCase {
    private func at(_ step: IntroStep) -> IntroFlow { IntroFlow(facts: IntroFacts(), resumingAt: step.rawValue) }

    func testStepsRunInOrderAndThenFinish() {
        var f = IntroFlow(facts: IntroFacts())
        var seen = [f.step]
        while f.handle(.next) == .moved { seen.append(f.step) }
        XCTAssertEqual(seen, [.hello, .name, .open, .page, .lock, .arrange, .add, .done])
        XCTAssertTrue(f.isLast)
        XCTAssertEqual(f.handle(.next), .finished)
    }

    func testBackStopsAtTheFirstStepAndStartsAStepAfresh() {
        var f = at(.lock)
        XCTAssertEqual(f.handle(.locked), .stageChanged)
        XCTAssertEqual(f.handle(.back), .moved)
        XCTAssertEqual(f.step, .page); XCTAssertEqual(f.stage, .waiting)
        f = IntroFlow(facts: IntroFacts())
        XCTAssertEqual(f.handle(.back), .none)
        XCTAssertEqual(f.step, .hello)
    }

    func testEachGestureOnlyCountsOnItsOwnStep() {
        let gestures: [IntroStep: IntroFlow.Event] = [.open: .opened, .page: .pageChanged, .lock: .locked, .arrange: .editingEnded]
        for step in IntroStep.allCases {
            for (owner, event) in gestures {
                var f = at(step)
                XCTAssertEqual(f.handle(event), owner == step ? .stageChanged : .none, "\(event) on \(step)")
            }
        }
    }

    func testLockingTakesTwoParts() {
        var f = at(.lock)
        XCTAssertEqual(f.handle(.pointerLeft), .none, "leaving before locking teaches nothing")
        XCTAssertEqual(f.handle(.locked), .stageChanged); XCTAssertEqual(f.stage, .midway)
        XCTAssertEqual(f.handle(.locked), .none)
        XCTAssertEqual(f.handle(.pointerLeft), .stageChanged); XCTAssertEqual(f.stage, .succeeded)
    }

    func testUnlockingAgainGoesBackToTheStart() {
        var f = at(.lock)
        _ = f.handle(.locked)
        XCTAssertEqual(f.handle(.unlocked), .stageChanged); XCTAssertEqual(f.stage, .waiting)
        XCTAssertEqual(f.handle(.unlocked), .none)
    }

    func testResumesWhereItWasLeft() {
        XCTAssertEqual(at(.arrange).step, .arrange)
        XCTAssertEqual(IntroFlow(facts: IntroFacts(), resumingAt: "a step from the future").step, .hello)
    }

    func testOnePageMeansNoPageStep() {
        let one = IntroFacts(pageCount: 1)
        XCTAssertFalse(IntroFlow(facts: one).steps.contains(.page))
        XCTAssertEqual(IntroFlow(facts: one, resumingAt: "page").step, .hello)
    }

    func testWhoSeesItAtLaunch() {
        XCTAssertEqual(IntroStart.step(onboarded: false, savedStep: nil, hadSettings: false), "hello", "a new download")
        XCTAssertEqual(IntroStart.step(onboarded: false, savedStep: "lock", hadSettings: true), "lock", "quit halfway")
        XCTAssertNil(IntroStart.step(onboarded: true, savedStep: nil, hadSettings: true), "finished or skipped")
        XCTAssertNil(IntroStart.step(onboarded: true, savedStep: "lock", hadSettings: true))
        XCTAssertNil(IntroStart.step(onboarded: false, savedStep: nil, hadSettings: true), "used SmartNotch before, never finished the old setup")
    }

    func testWordsFollowTheMac() {
        XCTAssertTrue(IntroCopy.body(.hello, .waiting, IntroFacts()).contains("around the camera"))
        XCTAssertTrue(IntroCopy.body(.hello, .waiting, IntroFacts(hasNotch: false)).contains("at the top of your screen"))
        XCTAssertEqual(IntroCopy.title(.open, .waiting, IntroFacts(hoverOpens: false)), "Click the notch")
        XCTAssertEqual(IntroCopy.title(.page, .succeeded, IntroFacts(musicPlaying: false)), "Your music plays here.")
        for step in IntroStep.allCases {
            XCTAssertFalse(IntroCopy.title(step, .waiting, IntroFacts()).isEmpty)
            if step != .name { XCTAssertFalse(IntroCopy.body(step, .waiting, IntroFacts()).isEmpty, "\(step)") }
        }
    }

    func testTipsShowOnceAndNeverOverAnythingImportant() {
        func can(_ pending: [String], intro: Bool = false, alert: Bool = false, hidden: Bool = false) -> Bool {
            IntroTip.canShow(.music, pending: pending, introRunning: intro, alertShowing: alert, notchHidden: hidden)
        }
        XCTAssertTrue(can(["music", "shelf"]))
        XCTAssertFalse(can(["shelf"]), "already said")
        XCTAssertFalse(can(["music"], intro: true)); XCTAssertFalse(can(["music"], alert: true)); XCTAssertFalse(can(["music"], hidden: true))
    }
}

final class GreetingNameTests: XCTestCase {
    func testUsesTheAnswerThenTheAccount() {
        XCTAssertEqual(GreetingName.resolve(saved: "Robin", account: "Alex Rivera"), "Robin")
        XCTAssertEqual(GreetingName.resolve(saved: nil, account: "Alex Rivera"), "Alex", "never asked")
        XCTAssertNil(GreetingName.resolve(saved: "", account: "Alex Rivera"), "asked, and left blank")
        XCTAssertNil(GreetingName.resolve(saved: "   ", account: "Alex Rivera"))
        XCTAssertNil(GreetingName.resolve(saved: nil, account: ""))
    }

    func testTidiesWhatWasTyped() {
        XCTAssertEqual(GreetingName.clean("  Mary \n Jane "), "Mary Jane")
        XCTAssertEqual(GreetingName.clean(String(repeating: "a", count: 60)).count, GreetingName.limit)
    }

    func testPreviewGreetsAsYouType() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let nine = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9))!
        XCTAssertEqual(GreetingName.preview(typed: "Robin", at: nine, calendar: cal), "“Good morning, Robin.” It stays on this Mac.")
        XCTAssertEqual(GreetingName.preview(typed: " ", at: nine, calendar: cal), "“Good morning.” It stays on this Mac.")
    }
}

final class IntroConfigTests: XCTestCase {
    func testConfigRoundTripsAndOldFilesStillLoad() throws {
        var c = DisplayConfig(); c.userName = "Robin"; c.introStep = "lock"; c.pendingTips = ["music"]
        XCTAssertEqual(try ConfigMigrator.decode(ConfigMigrator.encode(c)), c)
        let old = try ConfigMigrator.decode(Data(#"{"version":4,"onboarded":true}"#.utf8))
        XCTAssertNil(old.userName); XCTAssertNil(old.introStep); XCTAssertEqual(old.pendingTips, [])
    }
}

/// The introduction and the config, through the real app context.
@MainActor
final class IntroControllerTests: XCTestCase {
    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("c.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-intro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func makeContext() -> AppContext {
        let stats = MockStatsProvider(); stats.autoRun = false
        let quotes = MockQuoteProvider(); quotes.autoRun = false
        return AppContext(configURL: url, mediaProvider: MockMediaProvider(autoplay: false), statsProvider: stats,
                          sharingDetector: MockSharingDetector(), calendarProvider: MockCalendarProvider(),
                          quoteProvider: quotes, shelfDirectory: dir.appendingPathComponent("shelf"), activitySources: [:])
    }

    func testFirstLaunchWalksThroughAndFinishes() {
        let ctx = makeContext()
        ctx.intro.startIfNeeded()
        XCTAssertEqual(ctx.intro.flow?.step, .hello)
        ctx.intro.next()
        XCTAssertEqual(ctx.configStore.config.introStep, "name", "saved, to pick up from here")
        ctx.intro.typedName = "  Robin "
        ctx.intro.next()
        XCTAssertEqual(ctx.configStore.config.userName, "Robin")
        XCTAssertEqual(ctx.greetingName, "Robin")
        for _ in 0..<5 { ctx.intro.next() }
        XCTAssertEqual(ctx.intro.flow?.step, .done)
        ctx.intro.next()
        XCTAssertNil(ctx.intro.flow)
        let c = ctx.configStore.config
        XCTAssertTrue(c.onboarded); XCTAssertNil(c.introStep)
        XCTAssertEqual(Set(c.pendingTips), ["music", "shelf"])
    }

    func testSkippingCountsAsDoneAndKeepsTheAccountName() {
        let ctx = makeContext()
        ctx.intro.startIfNeeded()
        ctx.intro.next()
        ctx.intro.typedName = "Half typed"
        ctx.intro.skip()
        XCTAssertNil(ctx.intro.flow)
        XCTAssertTrue(ctx.configStore.config.onboarded)
        XCTAssertNil(ctx.configStore.config.userName)
        ctx.intro.startIfNeeded()
        XCTAssertNil(ctx.intro.flow, "never asks twice")
    }

    func testReplayKeepsChoicesAndIsNotResumed() {
        let ctx = makeContext()
        ctx.configStore.edit { $0.onboarded = true; $0.userName = "Robin"; $0.extras.calendar = true }
        ctx.intro.startIfNeeded()
        XCTAssertNil(ctx.intro.flow)
        ctx.intro.start()
        XCTAssertEqual(ctx.intro.typedName, "Robin")
        ctx.intro.next(); ctx.intro.next()
        XCTAssertNil(ctx.configStore.config.introStep)
        ctx.intro.skip()
        XCTAssertEqual(ctx.configStore.config.userName, "Robin")
        XCTAssertTrue(ctx.configStore.config.extras.calendar)
    }

    func testPeopleWhoAlreadyUseItStayUndisturbed() throws {
        try Data(#"{"version":4,"onboarded":false,"preset":"monitor"}"#.utf8).write(to: url)
        let ctx = makeContext()
        ctx.intro.startIfNeeded()
        XCTAssertNil(ctx.intro.flow)
        XCTAssertTrue(ctx.configStore.config.onboarded)
        XCTAssertTrue(ctx.configStore.config.pendingTips.isEmpty, "they know about music and the shelf")
    }

    func testRefusedPermissionTurnsTheSwitchBackOff() async {
        let ctx = makeContext()
        ctx.intro.start(at: .add)
        ctx.intro.set(.calendar, on: true)
        XCTAssertTrue(ctx.configStore.config.extras.calendar)
        ctx.intro.refused(.calendar)
        XCTAssertFalse(ctx.configStore.config.extras.calendar)
        XCTAssertTrue(ctx.intro.denied.contains(.calendar))
        ctx.intro.set(.calendar, on: true)
        XCTAssertFalse(ctx.intro.denied.contains(.calendar), "trying again clears the note")
        ctx.intro.skip()
    }
}
