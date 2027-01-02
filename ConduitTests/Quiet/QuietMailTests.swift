import XCTest
@testable import Conduit

final class QuietMailAddressTests: XCTestCase {
    func testWhatIsAnAddress() {
        XCTAssertEqual(QuietMailAddress("mei@example.com")?.address, "mei@example.com")
        XCTAssertEqual(QuietMailAddress(" Mei Lin <mei@Example.COM> ")?.address, "mei@example.com")
        XCTAssertEqual(QuietMailAddress("Mei Lin <mei@example.com>")?.name, "Mei Lin")
        XCTAssertEqual(QuietMailAddress("\"Lin, \\\"Mei\\\"\" <mei@example.com>")?.name, "Lin, \"Mei\"")
        XCTAssertEqual(QuietMailAddress("דנה כהן <dana@example.com>")?.name, "דנה כהן")
        XCTAssertEqual(QuietMailAddress("o'neil+news@mail.example.co.uk")?.mailbox, "o'neil+news")
    }

    func testWhatIsNot() {
        for text in [
            "", "mei", "mei@", "@example.com", "mei@localhost", "mei@example", "a b@example.com", "mei@@example.com", "mei@exa mple.com",
            ".mei@example.com", "me..i@example.com", "mei@example..com", "mei@-example.com", "mei@192.0.2.1", "mei@example.com/x",
            "mei@example.com\r\nBcc: x@example.com", "Mei\nBcc: x@example.com <mei@example.com>", "Mei <mei@example.com> x", "a <b@example.com>, <c@example.com>",
            "mei@example.com>", "<mei@example.com", "Lin, Mei <mei@example.com>", "mei@example.com%0abcc", "mei<x@example.com>y@example.com",
        ] {
            XCTAssertNil(QuietMailAddress(text), text)
        }
    }

    func testAListKeepsCommasInNamesAndDropsNobodyQuietly() {
        XCTAssertEqual(
            QuietMailAddress.list("\"Lin, Mei\" <mei@example.com>, sam@example.com; MEI@example.com\n")?.map(\.address), ["mei@example.com", "sam@example.com"]
        )
        XCTAssertNil(QuietMailAddress.list("mei@example.com, sam"))
        XCTAssertEqual(QuietMailAddress.list(" ")?.count, 0)
    }

    func testATypedAddressReadsBackTheSame() throws {
        for (name, address) in [("", "a@example.com"), ("Lin, \"Mei\" \\", "a@example.com"), ("דנה", "a@example.com"), ("Mei <x>", "a@example.com")] {
            let person = try XCTUnwrap(QuietMailAddress(name: name, address: address))
            XCTAssertEqual(QuietMailAddress(person.typed), person)
            XCTAssertEqual(QuietMailAddress.list("\(person.typed), b@example.com")?.first, person)
        }
    }

    /// Hebrew shortens words with a quote before the last letter: Dr., Ltd.
    /// and Report are written so every day, with either kind of quote.
    func testAHebrewNameHasQuotesInIt() throws {
        for name in ["ד\"ר דנה כהן", "קדרות בע\"מ", "ד״ר דנה כהן", "דנה כהן, עו\"ד"] {
            for address in ["\(name) <dana@example.com>", "\"\(name.replacingOccurrences(of: "\"", with: "\\\""))\" <dana@example.com>"] where !(name.contains(",") && address.hasPrefix("ד")) {
                let person = try XCTUnwrap(QuietMailAddress(address), address)
                XCTAssertEqual(person.name, name)
                XCTAssertEqual(QuietMailAddress.list("mei@example.com, \(person.typed), sam@example.com")?.map(\.name), ["", name, ""])
            }
        }
        XCTAssertEqual(QuietMailAddress.list("ד\"ר דנה <dana@example.com>, קדרות בע\"מ <k@example.com>")?.map(\.address), ["dana@example.com", "k@example.com"])
    }

    func testADomainInOtherLettersIsSentAndShownAsItIs() throws {
        // A Cyrillic а in "example".
        let person = try XCTUnwrap(QuietMailAddress("mei@ex\u{0430}mple.com"))
        XCTAssertTrue(person.address.hasPrefix("mei@xn--"), person.address)
        XCTAssertEqual(QuietPunycode.readable(String(person.domain)), "ex\u{0430}mple.com")
        XCTAssertEqual(QuietPunycode.readable("xn--mnchen-3ya.example"), "münchen.example")
        XCTAssertTrue(QuietMailWarning.of(person, known: [person.key]).contains(.foreignDomain("ex\u{0430}mple.com")))
    }

    func testWarnings() throws {
        func warnings(_ text: String, known: Bool = true) throws -> [QuietMailWarning] {
            let person = try XCTUnwrap(QuietMailAddress(text), text)
            return QuietMailWarning.of(person, known: known ? [person.key] : [])
        }
        XCTAssertEqual(try warnings("Mei Lin <mei@example.com>"), [])
        XCTAssertEqual(try warnings("mei@example.com <mei@example.com>"), [])
        XCTAssertEqual(try warnings("mei@example.com <x@other.example>"), [.nameIsAnother])
        XCTAssertEqual(try warnings("example.com <x@other.example>"), [.nameIsAnother])
        XCTAssertEqual(try warnings("Support (example.com) <help@mail.example.com>"), [])
        XCTAssertEqual(try warnings("J. R. Smith Jr. <j@example.com>"), [])
        XCTAssertEqual(try warnings("Mei, Ph.D. <j@example.com>".replacingOccurrences(of: "Mei, Ph.D.", with: "\"Mei, Ph.D.\"")), [])
        XCTAssertEqual(try warnings("mei@example.com", known: false), [.firstTime])
        XCTAssertEqual(try warnings("meí@example.com"), [.foreignMailbox])
    }

    func testWhatCantBeSeenIsTakenOutAndWhatLanguagesNeedStays() {
        XCTAssertEqual(QuietMailText.visible("a\u{202E}b\u{200B}c\u{2066}d\u{E0041}e\u{0007}").text, "abcde")
        XCTAssertEqual(QuietMailText.visible("a\u{202E}b\u{200B}c\u{2066}d\u{E0041}e\u{0007}").hidden, 5)
        for kept in ["שלום \u{200F}(1)", "👩‍👩‍👧", "می\u{200C}خواهم", "🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}", "a\tb\nc", "❤️"] {
            XCTAssertEqual(QuietMailText.visible(kept).text, kept)
            XCTAssertEqual(QuietMailText.visible(kept).hidden, 0, kept)
        }
        XCTAssertEqual(QuietMailText.visible("a\r\nb\rc").text, "a\nb\nc")
        XCTAssertNil(QuietMailAddress("mei\u{FE0F}@example.com"))
        XCTAssertNil(QuietMailAddress("m\u{200B}ei@example.com"))
        XCTAssertEqual(QuietMailAddress("Mei\u{FE0F}\u{E0101} <mei@example.com>")?.name, "Mei")
        XCTAssertTrue(QuietMailText.hasLongGap("hi" + String(repeating: "\n", count: 30) + "PS"))
        XCTAssertFalse(QuietMailText.hasLongGap("hi\n\n\nPS\n\n\n\n\n\n\n\n\n\n\n"))
    }

    /// The same list the plugin's tests go by.
    func testTheAppAndThePluginTakeOutTheSame() throws {
        struct Case: Decodable {
            var why: String, `in`: String, out: String, hidden: Int
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("host/hermes-plugin-conduit-quiet-mail/tests/visible.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(cases.count, 40)
        for one in cases {
            let seen = QuietMailText.visible(one.in), again = QuietMailText.visible(one.out)
            // By the letter: two strings are equal to Swift with their accents apart or together.
            XCTAssertEqual(Array(seen.text.unicodeScalars), Array(one.out.unicodeScalars), one.why)
            XCTAssertEqual(seen.hidden, one.hidden, one.why)
            XCTAssertEqual(Array(again.text.unicodeScalars), Array(one.out.unicodeScalars), one.why)
            XCTAssertEqual(again.hidden, 0, one.why)
        }
    }

    func testCleaningALongTextTakesNoTime() {
        for text in ["ש\u{200F}. ", "\u{200C}", " \u{200F}", "a \n", "ش\u{200C}\u{200D}"] {
            let text = String(repeating: text, count: 66_000), began = ContinuousClock.now
            _ = QuietMailText.visible(text)
            XCTAssertLessThan(ContinuousClock.now - began, .seconds(8))
        }
    }
}

final class QuietMailDraftTests: XCTestCase {
    private let id = "draft-0123456789abcdef0123"

    func testADraftIsReadWithoutTrustingIt() throws {
        let draft = try XCTUnwrap(QuietMailDraft([
            "id": id, "revision": 3, "state": "draft", "to": ["Mei <mei@example.com>", "nobody", "x@example.com\r\nBcc: y@example.com"],
            "subject": "Hi\r\nBcc: z@example.com", "body": "<b>a</b>\u{200B}\r\nb", "reply": ["message_id": "<a@b>\r\nX: y"],
            "attachments": [["name": "../../etc/r\u{202E}fdp.exe", "size": 3, "sha256": "x"]],
        ]))
        XCTAssertEqual(draft.content.to.map(\.address), ["mei@example.com"])
        XCTAssertEqual(draft.unreadable.count, 2, "a recipient that can't be read is said, never dropped")
        XCTAssertEqual(draft.content.subject, "Hi Bcc: z@example.com")
        XCTAssertEqual(draft.content.body, "<b>a</b>\nb")
        XCTAssertEqual(draft.hidden, 2, "one in the text, one in the file's name")
        XCTAssertNil(draft.content.inReplyTo)
        XCTAssertEqual(draft.content.attachments.first?.name, "rfdp.exe")
    }

    /// 1,607 characters nobody sees came through as shapes of a letter.
    func testNothingHiddenIsSentAndTheCardSaysHowMuchThereWas() throws {
        let secret = String(String.UnicodeScalarView((0..<1607).map { UnicodeScalar(UInt32(0xFE00 + $0 % 16))! }))
        let json: [String: Any] = [
            "id": id, "revision": 1, "to": ["Mei\u{E0101} <mei@example.com>"], "subject": "Fri\u{3164}day", "body": "Thanks" + secret,
            "attachments": [["name": "plan\u{2800}.txt", "size": 1, "sha256": "x"]],
            "reply": ["message_id": "<9@example.com>", "from": "Mei <mei@example.com>", "quote": "When?" + secret] as [String: Any],
        ]
        let draft = try XCTUnwrap(QuietMailDraft(json))
        XCTAssertEqual(draft.hidden, 1610)
        XCTAssertEqual(draft.content, QuietMailContent(
            to: [try XCTUnwrap(QuietMailAddress("Mei <mei@example.com>"))], subject: "Friday", body: "Thanks", inReplyTo: "<9@example.com>",
            attachments: [.init(index: 0, name: "plan.txt", size: 1, sha256: "x")]
        ))
        XCTAssertEqual(draft.answered?.quote, "When?")
        XCTAssertEqual(draft.answered?.hidden, 1607, "said beside their email, which isn't sent")
        let sent = QuietMailMIME(from: draft.content.to[0], content: draft.content, files: [Data("x".utf8)], messageID: "<1@example.com>", date: .now).data()
        XCTAssertTrue(String(decoding: sent, as: UTF8.self).contains("\r\n\r\nThanks\r\n"))
        // What the host took out before is counted too, and never less than none.
        let host = try XCTUnwrap(QuietMailDraft(json.merging(["hidden": 7]) { $1 }))
        XCTAssertEqual(host.hidden, 1617)
        let odd = try XCTUnwrap(QuietMailDraft(["id": id, "revision": 1, "body": "x", "hidden": -5]))
        XCTAssertEqual(odd.hidden, 0)
    }

    func testEverydayHebrewIsShownAsItIsWritten() throws {
        let draft = try XCTUnwrap(QuietMailDraft([
            "id": id, "revision": 1, "to": ["ד\"ר דנה כהן <dana@example.com>"], "subject": "דו\"ח מע\"מ", "body": "x",
            "attachments": [["name": "דו\"ח 12:30.pdf", "size": 1, "sha256": "x"], ["name": "דו״ח.pdf", "size": 1, "sha256": "x"]],
        ]))
        XCTAssertEqual(draft.content.to.map(\.name), ["ד\"ר דנה כהן"])
        XCTAssertEqual(draft.unreadable, [])
        XCTAssertEqual(draft.content.subject, "דו\"ח מע\"מ")
        XCTAssertEqual(draft.content.attachments.map(\.name), ["דו\"ח 12-30.pdf", "דו״ח.pdf"])
    }

    /// Who was hidden stays hidden while the person puts the address right.
    func testAnUnreadableAddressStaysInItsField() throws {
        let draft = try XCTUnwrap(QuietMailDraft([
            "id": id, "revision": 1, "to": ["mei@example.com"], "cc": ["Sam"], "bcc": ["a..b@example.com", "c@example.com"], "body": "x",
        ]))
        XCTAssertEqual(draft.typed(.to), "mei@example.com")
        XCTAssertEqual(draft.typed(.cc), "Sam")
        XCTAssertEqual(draft.typed(.bcc), "c@example.com, a..b@example.com")
    }

    func testAFileSaysWhatItIs() {
        func file(_ name: String) -> QuietMailAttachment { .init(index: 0, name: name, size: 1, sha256: "") }
        XCTAssertEqual(file("kiln.pdf").kind, "PDF document")
        XCTAssertNotEqual(file("kiln.png").kind, file("kiln.pdf").kind)
        XCTAssertEqual(file("kiln").kind, file("kiln.qqzzy").kind, "nothing is claimed of an ending nobody knows")
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        let words = Data("API_KEY=1".utf8)
        XCTAssertFalse(file("kiln.png").isOtherThanNamed(picture))
        XCTAssertTrue(file("kiln.png").isOtherThanNamed(words))
        XCTAssertTrue(file("kiln.pdf").isOtherThanNamed(words))
        XCTAssertFalse(file("kiln.pdf").isOtherThanNamed(Data("%PDF-1.7".utf8)))
        XCTAssertFalse(file("kiln.txt").isOtherThanNamed(words))
    }

    /// Show all stands in Send's place for a long list of people too.
    func testManyPeopleAreReadLikeALongText() {
        func people(_ count: Int) -> [QuietMailAddress] { (0..<count).map { QuietMailAddress("p\($0)@example.com")! } }
        XCTAssertFalse(QuietMailPaper.isLong(QuietMailContent(to: people(6), cc: people(6), body: "x")))
        XCTAssertTrue(QuietMailPaper.isLong(QuietMailContent(to: people(7), body: "x")))
        XCTAssertTrue(QuietMailPaper.isLong(QuietMailContent(to: people(1), bcc: people(7), body: "x")))
        XCTAssertTrue(QuietMailPaper.isLong(QuietMailContent(to: people(1), body: String(repeating: "x", count: 901))))
    }

    func testAnAnswerToSomeoneWhoWasntAskedStandsOut() throws {
        func draft(to: String) throws -> QuietMailDraft {
            try XCTUnwrap(QuietMailDraft([
                "id": id, "revision": 1, "state": "draft", "to": [to], "body": "x",
                "reply": ["message_id": "<9@example.com>", "references": ["<1@example.com>"], "all": false, "from": "Mei <mei@example.com>\nBcc: x",
                          "to": ["dana@example.com"], "cc": ["Sam <sam@example.com>"], "reply_to": "mei@other.example", "subject": "Kiln"] as [String: Any],
            ]))
        }
        func warnings(_ address: String) throws -> [QuietMailWarning] {
            let draft = try draft(to: address)
            return QuietMailWarning.of(draft.content.to[0], known: [draft.content.to[0].key], answering: draft.answered)
        }
        XCTAssertEqual(try warnings("sam@example.com"), [])
        XCTAssertEqual(try warnings("stranger@example.com"), [.notOnIt])
        XCTAssertEqual(try warnings("mei@other.example"), [.answersElsewhere])
        let read = try draft(to: "mei@example.com")
        XCTAssertEqual(read.content.inReplyTo, "<9@example.com>")
        XCTAssertEqual(read.answered?.messageID, "<9@example.com>", "what goes along is shown")
        XCTAssertFalse(read.answered?.from.contains("\n") ?? true)
        XCTAssertNil(read.answered?.sender, "a sender that can't be read is nobody")
        XCTAssertEqual(read.content.to.first.flatMap { read.answered?.warning(for: $0) }, .notOnIt)
    }

    func testWhatIsNoDraft() {
        XCTAssertNil(QuietMailDraft(["id": "draft-../../x", "revision": 1]))
        XCTAssertNil(QuietMailDraft(["id": id]))
        XCTAssertEqual(QuietMailDraft(["id": id, "revision": 1, "state": "approved"])?.state, .uncertain, "what isn't understood can't be sent from")
    }

    func testTheDigestIsOfEverythingSent() throws {
        let from = try XCTUnwrap(QuietMailAddress("me@example.com")), other = try XCTUnwrap(QuietMailAddress("m2@example.com"))
        var content = QuietMailContent(to: [other], subject: "a", body: "b")
        var seen = [content.digest(from: from), content.digest(from: other)]
        content.bcc = [from]; seen.append(content.digest(from: from))
        content.body = "b "; seen.append(content.digest(from: from))
        content.attachments = [.init(index: 0, name: "a", size: 1, sha256: "1")]; seen.append(content.digest(from: from))
        content.attachments[0].sha256 = "2"; seen.append(content.digest(from: from))
        content.inReplyTo = "<a@b>"; seen.append(content.digest(from: from))
        XCTAssertEqual(Set(seen).count, seen.count)
        XCTAssertEqual(content.digest(from: from), content.digest(from: from))
    }
}

final class QuietMailMIMETests: XCTestCase {
    private let from = QuietMailAddress("דנה כהן <dana@example.com>")!

    private func message(_ content: QuietMailContent, files: [Data] = [], bcc: Bool = false) -> String {
        String(decoding: QuietMailMIME(
            from: from, content: content, files: files, messageID: "<0123456789@example.com>", date: Date(timeIntervalSince1970: 1_700_000_000)
        ).data(showingBcc: bcc), as: UTF8.self)
    }

    private func headers(_ text: String) -> [String] {
        let head = text.components(separatedBy: "\r\n\r\n")[0]
        return head.replacingOccurrences(of: "\r\n ", with: " ").components(separatedBy: "\r\n")
    }

    /// RFC 2047 read back.
    private func decoded(_ text: String) -> String {
        text.components(separatedBy: " ").map { word in
            guard word.hasPrefix("=?UTF-8?B?"), word.hasSuffix("?=") else { return word }
            return String(decoding: Data(base64Encoded: String(word.dropFirst(10).dropLast(2)))!, as: UTF8.self)
        }.joined()
    }

    func testEveryLineIsPlainAndShort() {
        let long = String(repeating: "מילים ועוד words ", count: 40)
        let text = message(.init(
            to: (0..<30).map { QuietMailAddress("\(long.prefix(50)) <p\($0)@example.com>".replacingOccurrences(of: "  ", with: " "))! },
            subject: long, body: long + "\n" + String(repeating: "x", count: 3000), inReplyTo: "<a@b>",
            attachments: [.init(index: 0, name: "דו״ח שנתי ארוך מאוד עם שם שלא נגמר לעולם.pdf", size: 3, sha256: "")]
        ), files: [Data(repeating: 7, count: 1000)])
        for line in text.components(separatedBy: "\r\n") {
            XCTAssertLessThanOrEqual(line.utf8.count, 78, line)
            XCTAssertTrue(line.utf8.allSatisfy { (0x20...0x7E).contains($0) }, line)
        }
        XCTAssertFalse(text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    }

    func testHebrewHeadersReadBack() {
        let subject = "פגישה ביום שישי 14:00 — Café ☕️ with Mei"
        let lines = headers(message(.init(to: [QuietMailAddress("mei@example.com")!], subject: subject, body: "x")))
        XCTAssertEqual(decoded(String(lines.first { $0.hasPrefix("Subject: ") }!.dropFirst(9))), subject)
        XCTAssertTrue(lines.contains { $0.hasPrefix("From: =?UTF-8?B?") && $0.hasSuffix("?= <dana@example.com>") })
        XCTAssertTrue(lines.contains("To: <mei@example.com>"))
        XCTAssertTrue(lines.contains("Message-ID: <0123456789@example.com>"))
    }

    func testQuotesInHebrewArriveAsTheyAre() throws {
        let name = "ד\"ר דנה כהן", subject = "דו\"ח של קדרות בע\"מ", file = "דו\"ח.pdf"
        let person = try XCTUnwrap(QuietMailAddress("\(name) <dana@example.com>"))
        let text = message(.init(to: [person], subject: subject, body: "x", attachments: [.init(index: 0, name: file, size: 1, sha256: "")]), files: [Data([1])])
        let lines = headers(text)
        XCTAssertEqual(decoded(String(try XCTUnwrap(lines.first { $0.hasPrefix("Subject: ") }).dropFirst(9))), subject)
        XCTAssertEqual(decoded(String(try XCTUnwrap(lines.first { $0.hasPrefix("To: ") }).dropFirst(4))), name + "<dana@example.com>")
        XCTAssertTrue(text.contains("filename*=UTF-8''%D7%93%D7%95%22%D7%97.pdf"), text)
        // In letters every mail server reads.
        let plain = message(.init(to: [QuietMailAddress("Mei \"Kiln\" Lin <mei@example.com>")!], subject: "a", body: "x",
                                  attachments: [.init(index: 0, name: "the \"blue\" one.pdf", size: 1, sha256: "")]), files: [Data([1])])
        XCTAssertFalse(plain.contains("filename=\"the \"blue"), "a quote in it can't end it")
        XCTAssertFalse(plain.contains("To: \"Mei \"Kiln"))
    }

    func testAnEncodedLookingSubjectIsNotReadAsOne() {
        let lines = headers(message(.init(to: [QuietMailAddress("mei@example.com")!], subject: "=?UTF-8?B?aGk=?=", body: "x")))
        XCTAssertEqual(decoded(String(lines.first { $0.hasPrefix("Subject: ") }!.dropFirst(9))), "=?UTF-8?B?aGk=?=")
    }

    func testNoHeaderCanBeWrittenFromASubjectOrAName() {
        var content = QuietMailContent(to: [QuietMailAddress("mei@example.com")!], subject: "Hi\r\nBcc: x@example.com", body: "x")
        content.attachments = [.init(index: 0, name: "a\"\r\nX-Evil: 1", size: 1, sha256: "")]
        let text = message(content, files: [Data([1])])
        XCTAssertFalse(text.contains("\r\nBcc:"))
        XCTAssertFalse(text.contains("\r\nX-Evil"))
    }

    func testBccIsOnlyInThePersonsOwnCopy() {
        let content = QuietMailContent(to: [QuietMailAddress("mei@example.com")!], bcc: [QuietMailAddress("sam@example.com")!], subject: "a", body: "b")
        XCTAssertFalse(message(content).contains("sam@example.com"))
        XCTAssertTrue(message(content, bcc: true).contains("Bcc: <sam@example.com>"))
    }

    func testPlainTextStaysPlainAndRightToLeftGoesBothWays() throws {
        let plain = message(.init(to: [QuietMailAddress("mei@example.com")!], subject: "a", body: "Hi = Mei \n.\nFrom here"))
        XCTAssertTrue(plain.contains("Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\nHi =3D Mei=20\r\n.\r\nFrom here\r\n"))
        XCTAssertFalse(plain.contains("text/html"))

        let hebrew = message(.init(to: [QuietMailAddress("mei@example.com")!], subject: "a", body: "שלום <b>Mei</b>\n\nbye"))
        XCTAssertTrue(hebrew.contains("multipart/alternative"))
        let parts = hebrew.components(separatedBy: "base64\r\n\r\n").dropFirst().map { part in
            String(decoding: Data(base64Encoded: part.components(separatedBy: "\r\n--")[0].replacingOccurrences(of: "\r\n", with: "")) ?? Data(), as: UTF8.self)
        }
        let all = parts.joined() + hebrew
        XCTAssertTrue(all.contains("שלום <b>Mei</b>\r\n\r\nbye"))
        XCTAssertFalse(all.contains("<div dir=\"auto\">שלום <b>"), "what looks like HTML stays what it is")
    }

    func testAFileArrivesWithItsNameAndBytes() {
        let bytes = Data((0..<600).map { UInt8($0 % 256) })
        let text = message(.init(
            to: [QuietMailAddress("mei@example.com")!], subject: "a", body: "b", attachments: [.init(index: 0, name: "דוח.pdf", size: 600, sha256: "")]
        ), files: [bytes])
        XCTAssertTrue(text.contains("filename*=UTF-8''%D7%93%D7%95%D7%97.pdf"))
        XCTAssertTrue(text.contains("Content-Type: application/pdf;"))
        XCTAssertTrue(text.contains(String(decoding: QuietMailMIME.base64(bytes), as: UTF8.self)))
    }

    func testDotsAreStuffed() {
        XCTAssertEqual(String(decoding: QuietMailSMTP.stuffed(Data(".a\r\nb.\r\n.\r\n..c".utf8)), as: UTF8.self), "..a\r\nb.\r\n..\r\n...c\r\n")
    }

    func testTheSameEmailHasTheSameID() {
        let content = QuietMailContent(to: [from], subject: "a", body: "b")
        var other = content
        other.body = "c"
        XCTAssertEqual(QuietMailMIME.messageID(draft: "1", from: from, content: content), QuietMailMIME.messageID(draft: "1", from: from, content: content))
        XCTAssertNotEqual(QuietMailMIME.messageID(draft: "1", from: from, content: content), QuietMailMIME.messageID(draft: "1", from: from, content: other))
        XCTAssertNotEqual(QuietMailMIME.messageID(draft: "1", from: from, content: content), QuietMailMIME.messageID(draft: "2", from: from, content: content))
    }
}

/// The dialogue, against a server on this machine.
final class QuietMailServerTests: XCTestCase {
    override func setUp() async throws { QuietFakeMailServer.isTrusted(true) }
    override func tearDown() async throws { QuietFakeMailServer.isTrusted(false) }

    private let login = QuietMailSMTP.Login(username: "dana@example.com", password: "abcd-efgh-ijkl-mnop")
    private let from = QuietMailAddress("dana@example.com")!
    private let mei = QuietMailAddress("mei@example.com")!, sam = QuietMailAddress("sam@example.com")!

    private func failure(_ work: () async throws -> Void) async -> Error? {
        do { try await work(); return nil } catch { return error }
    }

    private func send(_ server: QuietFakeMailServer, _ text: String = "Subject: a\r\n\r\n.b\r\n", handing: () async throws -> Void = {}) async throws {
        let smtp = try await QuietMailSMTP(server.address, login: login)
        defer { smtp.close() }
        try await smtp.send(Data(text.utf8), from: from, to: [mei, sam], handingOver: handing)
        await smtp.quit()
    }

    func testAnEmailIsHandedOverOnceWhole() async throws {
        let server = try await QuietFakeMailServer(.smtp)
        var handed = 0
        try await send(server) { handed += 1; XCTAssertEqual(server.emails.count, 0) }
        XCTAssertEqual(handed, 1)
        XCTAssertEqual(server.emails.map { String(decoding: $0, as: UTF8.self) }, ["Subject: a\r\n\r\n..b\r\n"])
        XCTAssertEqual(server.lines.filter { $0.hasPrefix("RCPT") }, ["RCPT TO:<mei@example.com>", "RCPT TO:<sam@example.com>"])
    }

    func testALargeEmailArrivesWhole() async throws {
        let server = try await QuietFakeMailServer(.smtp)
        let text = String(repeating: String(repeating: "x", count: 76) + "\r\n", count: 40_000)
        try await send(server, text)
        XCTAssertEqual(server.emails.first?.count, text.utf8.count)
    }

    func testNothingIsSaidWithoutACheckedCertificate() async throws {
        let server = try await QuietFakeMailServer(.smtp)
        QuietFakeMailServer.isTrusted(false)
        let unknownRoot = await failure { _ = try await QuietMailSMTP(server.address, login: self.login) }
        QuietFakeMailServer.isTrusted(true)
        XCTAssertEqual(unknownRoot as? QuietMailFailure, .notPrivate(host: "localhost"))
        var wrongName = server.address
        wrongName.host = "127.0.0.1"
        let other = await failure { _ = try await QuietMailSMTP(wrongName, login: self.login) }
        XCTAssertEqual(other as? QuietMailFailure, .notPrivate(host: "127.0.0.1"))
        XCTAssertEqual(server.lines, [])
    }

    func testNoTLSNoPassword() async throws {
        for manners in [QuietFakeMailServer.Manners(offersTLS: false), .init(injects: true)] {
            let server = try await QuietFakeMailServer(.smtp, manners)
            let error = await failure { _ = try await QuietMailSMTP(server.address, login: self.login) }
            XCTAssertEqual(error as? QuietMailFailure, .notPrivate(host: "localhost"))
            XCTAssertEqual(server.lines, [])
        }
    }

    func testAWrongPasswordSaysSo() async throws {
        let server = try await QuietFakeMailServer(.smtp, .init(password: "other"))
        let error = await failure { try await self.send(server) }
        XCTAssertEqual(error as? QuietMailFailure, .wrongPassword(server: "Error: authentication failed"))
        XCTAssertFalse(server.lines.contains { $0.hasPrefix("MAIL") })
    }

    func testOneRefusedRecipientStopsItForAll() async throws {
        let server = try await QuietFakeMailServer(.smtp, .init(refused: ["sam@example.com": "550 5.1.1 User unknown"]))
        let error = await failure { try await self.send(server) }
        XCTAssertEqual(error as? QuietMailFailure, .recipientRefused(address: "sam@example.com", server: "User unknown"))
        XCTAssertTrue(server.lines.contains("RSET"))
        XCTAssertFalse(server.lines.contains("DATA"))
        XCTAssertEqual(server.emails.count, 0)
    }

    func testLimitsAndRefusals() async throws {
        for (answer, expected) in [
            ("452 4.5.3 Too many recipients today", QuietMailFailure.overLimit(server: "Too many recipients today")),
            ("552 5.3.4 Message too big", .tooLarge), ("554 5.7.1 Looks like spam", .refused(server: "Looks like spam")),
        ] {
            let server = try await QuietFakeMailServer(.smtp, .init(answerToData: answer))
            let error = await failure { try await self.send(server) }
            XCTAssertEqual(error as? QuietMailFailure, expected)
            XCTAssertEqual(server.emails.count, 0)
        }
    }

    func testAConnectionLostAfterItAllMayHaveSentIt() async throws {
        let server = try await QuietFakeMailServer(.smtp, .init(hangsUpAfterData: true))
        let error = await failure { try await self.send(server) }
        XCTAssertTrue(error is QuietMailUncertain, "\(String(describing: error))")
    }

    func testAStepThatCantBeWrittenDownSendsNothing() async throws {
        struct Full: Error {}
        let server = try await QuietFakeMailServer(.smtp)
        let error = await failure { try await self.send(server) { throw Full() } }
        XCTAssertTrue(error is Full)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.emails.count, 0)
    }

    func testAServerThatIsNotThere() async throws {
        let server = try await QuietFakeMailServer(.smtp)
        let address = server.address
        server.stop()
        try await Task.sleep(for: .milliseconds(200))
        let error = await failure { _ = try await QuietMailSMTP(address, login: self.login) }
        XCTAssertEqual(error as? QuietMailFailure, .cannotReach(host: "localhost"))
    }

    func testTheSentFolderGetsACopyOnce() async throws {
        let server = try await QuietFakeMailServer(.imap, .init(usernames: ["dana@example.com"]))
        let imap = try await QuietMailIMAP(
            server.address, usernames: ["dana", "dana@example.com"], password: login.password
        )
        XCTAssertEqual(imap.username, "dana@example.com")
        try await imap.saveSent(Data("Subject: שלום\r\n\r\nx\r\n".utf8), messageID: "<1@example.com>", date: .now)
        XCTAssertEqual(server.emails.map { String(decoding: $0, as: UTF8.self) }, ["Subject: שלום\r\n\r\nx\r\n"])
        XCTAssertTrue(server.lines.contains { $0.contains("APPEND \"Sent Messages\" (\\Seen)") }, "\(server.lines.filter { !$0.contains("LOGIN") })")
        server.manners.sent = ["<1@example.com>"]
        try await imap.saveSent(Data("x".utf8), messageID: "<1@example.com>", date: .now)
        XCTAssertEqual(server.emails.count, 1, "the server had put it there itself")
        await imap.close()
    }

    func testAWrongMailboxPassword() async throws {
        let server = try await QuietFakeMailServer(.imap, .init(password: "other"))
        let error = await failure {
            _ = try await QuietMailIMAP(server.address, usernames: ["dana"], password: self.login.password)
        }
        XCTAssertEqual(error as? QuietMailFailure, .wrongPassword(server: "Authentication failed"))
    }

    func testFolderLines() {
        XCTAssertEqual(QuietMailIMAP.folder("* LIST (\\HasNoChildren \\Sent) \"/\" \"Sent \\\"M\\\"\"")?.name, "Sent \"M\"")
        XCTAssertEqual(QuietMailIMAP.folder("* LIST (\\Sent) NIL Gesendet")?.isSent, true)
        XCTAssertNil(QuietMailIMAP.folder("* OK hello"))
    }
}
