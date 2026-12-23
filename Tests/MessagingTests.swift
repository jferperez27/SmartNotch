import XCTest
@testable import SmartNotch

final class ChatDatabaseTests: XCTestCase {
    /// Builds the slice of a typedstream archive that holds the string.
    private func archive(_ text: String) -> Data {
        let body = Array(text.utf8)
        var d: [UInt8] = Array("\u{04}\u{0B}streamtyped\u{81}\u{E8}\u{03}\u{84}\u{01}@\u{84}\u{84}\u{84}\u{12}NSAttributedString\u{00}\u{84}\u{84}\u{08}NSObject\u{00}\u{85}\u{92}\u{84}\u{84}\u{84}\u{08}NSString".utf8)
        d += [0x01, 0x94, 0x84, 0x01, 0x2B]
        if body.count < 0x80 { d.append(UInt8(body.count)) }
        else { d += [0x81, UInt8(body.count & 0xFF), UInt8(body.count >> 8)] }
        d += body
        d += [0x86, 0x84, 0x02, 0x69, 0x49]
        return Data(d)
    }

    func testAttributedBodyShortString() {
        XCTAssertEqual(ChatDatabase.text(fromAttributedBody: archive("The review moved to 3 pm.")), "The review moved to 3 pm.")
    }

    func testAttributedBodyLongStringAndEmoji() {
        let long = String(repeating: "Perfect, see you there 👍 ", count: 12)
        XCTAssertEqual(ChatDatabase.text(fromAttributedBody: archive(long)), long)
    }

    func testAttributedBodyGarbageIsNil() {
        XCTAssertNil(ChatDatabase.text(fromAttributedBody: Data([1, 2, 3])))
        XCTAssertNil(ChatDatabase.text(fromAttributedBody: Data("NSString".utf8)))
    }

    func testAppleDatesInNanosecondsAndSeconds() {
        let d = Date(timeIntervalSinceReferenceDate: 700_000_000)
        XCTAssertEqual(ChatDatabase.date(fromApple: 700_000_000_000_000_000), d)
        XCTAssertEqual(ChatDatabase.date(fromApple: 700_000_000), d, "old databases store seconds")
        XCTAssertEqual(ChatDatabase.date(fromApple: ChatDatabase.appleTimestamp(d)), d)
    }

    func testCleanDropsAttachmentMarkers() {
        XCTAssertEqual(ChatDatabase.clean("\u{FFFC}Look at this\n  view "), "Look at this view")
    }

    func testUnreadableDatabaseReportsNoAccess() {
        let db = ChatDatabase(url: URL(fileURLWithPath: "/nonexistent/chat.db"))
        XCTAssertFalse(db.isReadable())
        XCTAssertThrowsError(try db.recentChats()) { XCTAssertEqual($0 as? ChatDatabase.ReadError, .noAccess) }
    }
}

final class MessageTextTests: XCTestCase {
    func testContactKeysMatchAcrossFormats() {
        XCTAssertEqual(ContactResolver.key(for: "+1 (555) 010-0000"), ContactResolver.key(for: "5550100000"))
        XCTAssertEqual(ContactResolver.key(for: "Lucas@Example.com"), "lucas@example.com")
    }

    func testHandleFormatting() {
        XCTAssertEqual(ChatDBMessagesProvider.formatHandle("+15550142200"), "+1 (555) 014-2200")
        XCTAssertEqual(ChatDBMessagesProvider.formatHandle("5550142200"), "(555) 014-2200")
        XCTAssertEqual(ChatDBMessagesProvider.formatHandle("a@b.c"), "a@b.c")
        XCTAssertEqual(ChatDBMessagesProvider.formatHandle("+44 20 7946 0000"), "+44 20 7946 0000")
    }

    func testInitialsAndGroupTitles() {
        XCTAssertEqual(MessageText.initials("Carmen Ruiz"), "CR")
        XCTAssertEqual(MessageText.initials("+1 (555) 014"), "+")
        XCTAssertEqual(MessageText.groupTitle(["Maya Chen", "Theo Park", "Ines Ruiz", "Sam Lee"]), "Maya, Theo & 2 more")
    }

    func testRelativeTimes() {
        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        XCTAssertEqual(MessageText.relative(now.addingTimeInterval(-5), now: now), "now")
        XCTAssertEqual(MessageText.relative(now.addingTimeInterval(-4 * 60), now: now), "4m")
    }
}

@MainActor
final class MessagesServiceTests: XCTestCase {
    func testFirstReadNeverAlertsThenNewIncomingDoes() async {
        let p = MockMessagesProvider()
        let s = MessagesService(provider: p)
        var got: [String] = []
        s.onIncoming = { _, m in got.append(m.text) }
        s.setEnabled(true)
        XCTAssertEqual(s.threads.count, 4)
        XCTAssertTrue(got.isEmpty, "existing messages are not news")
        p.receive("On my way", in: "any;-;lucas")
        XCTAssertEqual(got, ["On my way"])
        XCTAssertEqual(s.threads.first?.id, "any;-;lucas", "newest conversation first")
        _ = await s.send("See you", to: s.threads[0])
        XCTAssertEqual(got, ["On my way"], "your own replies don't alert")
        XCTAssertEqual(p.sent.last?.1, "See you")
    }

    func testEmptyReplyIsRefused() async {
        let s = MessagesService(provider: MockMessagesProvider())
        s.setEnabled(true)
        let ok = await s.send("   ", to: s.threads[0])
        XCTAssertFalse(ok)
        XCTAssertNotNil(s.lastError)
    }

    func testDisabledServiceIsInert() {
        let p = MockMessagesProvider()
        let s = MessagesService(provider: p)
        XCTAssertFalse(p.isRunning)
        s.setEnabled(true); s.setEnabled(false)
        XCTAssertFalse(p.isRunning)
        XCTAssertTrue(s.threads.isEmpty)
    }
}

final class GmailParseTests: XCTestCase {
    func testAddressParsing() {
        XCTAssertTrue(GmailParse.address(#""Priya Raman" <priya@x.example>"#) == ("Priya Raman", "priya@x.example"))
        XCTAssertTrue(GmailParse.address("jonas@example.com") == ("", "jonas@example.com"))
    }

    func testEncodedWords() {
        XCTAssertEqual(GmailParse.decodeWords("=?UTF-8?B?Q2Fmw6k=?= tonight"), "Café tonight")
        XCTAssertEqual(GmailParse.decodeWords("=?utf-8?Q?Caf=C3=A9_au_lait?="), "Café au lait")
        XCTAssertEqual(GmailParse.decodeWords("=?UTF-8?B?SGVs?= =?UTF-8?B?bG8=?="), "Hello", "space between encoded words is dropped")
        XCTAssertEqual(GmailParse.decodeWords("Plain subject"), "Plain subject")
    }

    func testItemFromMetadata() throws {
        let json: [String: Any] = [
            "id": "m1", "threadId": "t1", "labelIds": ["INBOX", "UNREAD", "STARRED"], "internalDate": "1700000000000",
            "snippet": "Here&#39;s the plan &amp; notes",
            "payload": ["headers": [["name": "From", "value": "Dana <dana@example.com>"], ["name": "Subject", "value": "Plan"],
                                    ["name": "Message-ID", "value": "<abc@mail>"]]],
        ]
        let item = try XCTUnwrap(GmailParse.item(from: json))
        XCTAssertEqual(item.sender, "Dana")
        XCTAssertEqual(item.snippet, "Here's the plan & notes")
        XCTAssertTrue(item.isUnread); XCTAssertTrue(item.isStarred)
        XCTAssertEqual(item.date, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(item.messageIDHeader, "<abc@mail>")
    }

    func testReplyThreadsUnderOriginal() {
        let item = MailItem(id: "m", threadID: "t", fromName: "José", fromEmail: "jose@example.com", subject: "Lunch?",
                            snippet: "", date: Date(), messageIDHeader: "<1@x>", references: "<0@x>")
        let raw = GmailParse.replyMessage(to: item, body: "Sounds good")
        XCTAssertTrue(raw.contains("Subject: Re: Lunch?"))
        XCTAssertTrue(raw.contains("In-Reply-To: <1@x>"))
        XCTAssertTrue(raw.contains("References: <0@x> <1@x>"))
        XCTAssertTrue(raw.contains("To: =?UTF-8?B?"), "non-ASCII names are encoded")
        XCTAssertTrue(raw.hasSuffix(Data("Sounds good".utf8).base64EncodedString()))
        let again = GmailParse.replyMessage(to: MailItem(id: "m", threadID: "t", fromName: "", fromEmail: "a@b.c", subject: "RE: x",
                                                        snippet: "", date: Date()), body: "y")
        XCTAssertTrue(again.contains("Subject: RE: x\r\n"), "no Re: Re:")
    }

    func testReplyHeadersCannotBeInjectedByTheSender() {
        // "Hi\r\nBcc: spy@evil.example", encoded so it survives as one header until decoded.
        let subject = GmailParse.decodeWords("=?UTF-8?B?\(Data("Hi\r\nBcc: spy@evil.example".utf8).base64EncodedString())?=")
        let item = MailItem(id: "m", threadID: "t", fromName: "Eve\r\nCc: a@evil.example", fromEmail: "eve@example.com", subject: subject,
                            snippet: "", date: Date(), messageIDHeader: "<1@x>\r\nX-Evil: 1", references: nil)
        let head = GmailParse.replyMessage(to: item, body: "ok").components(separatedBy: "\r\n\r\n")[0]
        let names = head.components(separatedBy: "\r\n").map { $0.components(separatedBy: ":")[0] }
        XCTAssertEqual(names, ["To", "Subject", "In-Reply-To", "References", "MIME-Version", "Content-Type", "Content-Transfer-Encoding"])
    }

    func testReplyQuotesNamesWithCommas() {
        let item = MailItem(id: "m", threadID: "t", fromName: "Raman, Priya", fromEmail: "priya@example.com", subject: "x", snippet: "", date: Date())
        XCTAssertTrue(GmailParse.replyMessage(to: item, body: "ok").hasPrefix("To: \"Raman, Priya\" <priya@example.com>\r\n"))
    }

    func testLoopbackRequestParsing() {
        XCTAssertEqual(LoopbackReceiver.queryParameters(fromRequest: "GET /?code=4%2Fabc&state=xyz HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
                       ["code": "4/abc", "state": "xyz"])
        XCTAssertNil(LoopbackReceiver.queryParameters(fromRequest: "GET /favicon.ico HTTP/1.1\r\n\r\n"))
    }

    func testPKCEChallengeMatchesRFCExample() {
        // RFC 7636 appendix B.
        XCTAssertEqual(PKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }
}

@MainActor
final class MailServiceTests: XCTestCase {
    func testArrivalsAfterFirstListOnly() async {
        let p = MockMailProvider()
        let s = MailService(provider: p)
        var got: [String] = []
        s.onArrival = { got.append($0.subject) }
        s.setEnabled(true)
        XCTAssertEqual(s.items.count, 3)
        XCTAssertTrue(got.isEmpty)
        p.receive(from: "Dana Okafor", subject: "Contract draft v3", snippet: "…")
        XCTAssertEqual(got, ["Contract draft v3"])
        await s.perform(.archive, on: s.items[0])
        XCTAssertEqual(s.items.count, 3)
        XCTAssertEqual(p.performed.first?.0, .archive)
        XCTAssertEqual(got.count, 1, "removing mail never alerts")
    }

    func testSignOutForgetsSeenMail() {
        let p = MockMailProvider()
        let s = MailService(provider: p)
        var got = 0
        s.onArrival = { _ in got += 1 }
        s.setEnabled(true)
        s.signOut(); p.signIn()
        XCTAssertEqual(got, 0, "signing back in doesn't re-announce the inbox")
    }
}

final class HeldOpenTests: XCTestCase {
    func testHeldSurvivesLeavingAndReleaseCollapses() {
        var m = NotchStateMachine()
        m.handle(.hoverEntered)
        m.handle(.click)
        m.handle(.setHeld(true))
        XCTAssertFalse(m.handle(.hoverExited).contains(.schedule(.collapse, after: 0.4)), "typing: leaving doesn't close")
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .expanded)
        XCTAssertTrue(m.handle(.setHeld(false)).contains(.schedule(.collapse, after: 0.4)), "done typing, cursor away: close")
        m.handle(.timerFired(.collapse))
        XCTAssertEqual(m.phase, .idle)
    }

    func testReleaseWhileHoveringOrPinnedKeepsItOpen() {
        var m = NotchStateMachine()
        m.handle(.click); m.handle(.setHeld(true))
        XCTAssertTrue(m.handle(.setHeld(false)).isEmpty, "cursor still on the notch")
        m.handle(.setPinned(true)); m.handle(.hoverExited)
        m.handle(.setHeld(true))
        XCTAssertTrue(m.handle(.setHeld(false)).isEmpty, "the lock still holds it")
    }
}

@MainActor
final class MessagingConfigTests: XCTestCase {
    func testOffByDefaultAndTabsHiddenUntilOn() {
        var c = DisplayConfig()
        XCTAssertFalse(c.extras.messages); XCTAssertFalse(c.extras.mail)
        XCTAssertFalse(visiblePageIDs(c).contains("messages"))
        c.extras.messages = true; c.extras.mail = true
        XCTAssertTrue(visiblePageIDs(c).contains("messages"))
        XCTAssertTrue(visiblePageIDs(c).contains("mail"))
    }

    func testTallTabsFitThePanel() {
        let tall = PageHeight.tall.rawValue
        XCTAssertGreaterThan(tall, PageHeight.regular.rawValue)
        XCTAssertLessThanOrEqual(tall + 8 + 38, NotchWindowController.panelSize.height, "body + dock fit the fixed panel")
    }
}
