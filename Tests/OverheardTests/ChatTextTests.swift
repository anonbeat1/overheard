import XCTest
@testable import Overheard

final class ChatTextTests: XCTestCase {
    func testListsAndHeadingsBecomeReadable() {
        XCTAssertEqual(AIChat.readable("## **Sicurezza**\n- mTLS\n  * Istio\n#tag"), "**Sicurezza**\n•  mTLS\n  •  Istio\n#tag")
    }

    func testBracketedMinutesAreFoundInSeconds() {
        XCTAssertEqual(AIChat.times("ore 15:00 [07:12–22:04] poi [1:47:19].").map(\.seconds), [432, 1324, 6439])
    }
}
