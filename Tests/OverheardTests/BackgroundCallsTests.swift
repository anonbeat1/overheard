import XCTest
@testable import Overheard

final class BackgroundCallsTests: XCTestCase {
    func testRecognizesOnlySupportedDesktopApps() {
        XCTAssertEqual(desktopMeetingSources(bundleIDs: ["Cisco-Systems.Spark"]), ["webex"])
        XCTAssertEqual(desktopMeetingSources(bundleIDs: ["com.webex.meetingmanager"]), ["webex"])
        XCTAssertEqual(desktopMeetingSources(bundleIDs: ["US.ZOOM.XOS"]), ["zoom"])
        XCTAssertTrue(desktopMeetingSources(bundleIDs: ["com.google.Chrome", "com.hnc.Discord", "us.zoom.xos.other"]).isEmpty)
    }

    func testGenericDetectionAcceptsUnknownAppsAndBrowsers() {
        let ownID = "com.anonbeat.overheard"
        XCTAssertEqual(BackgroundCalls.callBundleID(["com.example.Calls"], ownBundleID: ownID), "com.example.calls")
        XCTAssertEqual(BackgroundCalls.callBundleID(["com.google.Chrome"], ownBundleID: ownID), "com.google.chrome")
        XCTAssertNil(BackgroundCalls.callBundleID(["", ownID, "com.apple.replayd"], ownBundleID: ownID))
    }

    func testMutedDetectionRequiresMatchingCalendarPlatformAndDesktopAudio() {
        let zoom = "us.zoom.xos"
        XCTAssertEqual(BackgroundCalls.calendarCallBundleID([zoom], conferenceSources: ["zoom"]), zoom)
        XCTAssertNil(BackgroundCalls.calendarCallBundleID([zoom], conferenceSources: ["webex"]))
        XCTAssertNil(BackgroundCalls.calendarCallBundleID(["com.google.chrome"], conferenceSources: ["zoom"]))
        XCTAssertEqual(BackgroundCalls.conferenceSource(URL(string: "https://company.webex.com/meeting")!), "webex")
        XCTAssertNil(BackgroundCalls.conferenceSource(URL(string: "https://webex.com.example.org/meeting")!))
    }

    func testPendingCallEndsOnlyAfterTwoSilentChecks() {
        var call = PendingCall(bundleID: "net.whatsapp.whatsapp", source: "whatsapp")
        XCTAssertFalse(call.ended(active: false))
        XCTAssertFalse(call.ended(active: true))
        XCTAssertFalse(call.ended(active: false))
        XCTAssertTrue(call.ended(active: false))
    }

    func testAutomaticStartNeedsAudioOutputFromTheSameApp() {
        XCTAssertFalse(hasCallOutput("slack", outputBundleIDs: []))
        XCTAssertFalse(hasCallOutput("slack", outputBundleIDs: ["com.spotify.client"]))
        XCTAssertTrue(hasCallOutput("slack", outputBundleIDs: ["com.tinyspeck.slackmacgap.helper"]))
        XCTAssertTrue(hasCallOutput("meet", outputBundleIDs: ["com.spotify.client", "com.google.Chrome.helper"]))
        XCTAssertTrue(hasCallOutput("webex", outputBundleIDs: ["Cisco-Systems.Spark"]))
    }

    func testPromptsOnceAndIgnoresBriefAudioInterruption() {
        var detection = BackgroundCallDetection()
        XCTAssertNil(detection.launchSource("webex", appIsOpen: false))
        XCTAssertEqual(detection.launchSource("webex", appIsOpen: false), "webex")
        XCTAssertNil(detection.launchSource(nil, appIsOpen: false))
        XCTAssertNil(detection.launchSource("webex", appIsOpen: false))
        XCTAssertNil(detection.launchSource("webex", appIsOpen: false))
        XCTAssertNil(detection.launchSource(nil, appIsOpen: false))
        XCTAssertNil(detection.launchSource(nil, appIsOpen: false))
        XCTAssertNil(detection.launchSource("webex", appIsOpen: false))
        XCTAssertEqual(detection.launchSource("webex", appIsOpen: false), "webex")
    }

    func testQuittingOverheardDuringACallDoesNotReopenIt() {
        var detection = BackgroundCallDetection()
        XCTAssertNil(detection.launchSource("zoom", appIsOpen: true))
        XCTAssertNil(detection.launchSource("zoom", appIsOpen: false))
        XCTAssertNil(detection.launchSource("webex", appIsOpen: false))
        XCTAssertEqual(detection.launchSource("webex", appIsOpen: false), "webex")
    }
}
