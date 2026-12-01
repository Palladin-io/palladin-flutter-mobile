import Foundation
import XCTest
@testable import EntrySharingCore

final class AgentPairingLinkPolicyTests: XCTestCase {
  private let origin = "https://sharing.example.test"
  private let id = "00112233-4455-4677-8899-aabbccddeeff"

  func testAcceptsOnlyExactPairingPathOnTheConfiguredOrigin() {
    XCTAssertTrue(AgentPairingLinkPolicy.accepts(URL(string: origin + "/agent-pairing/" + id), origin: origin))
    for candidate in [
      "https://other.example.test/agent-pairing/" + id,
      origin + "/agent-pairing/" + id + "#v=1",
      origin + "/agent-pairing/" + id + "?next=/",
      origin + "/agent-pairing/" + id + "/approve",
      origin + "/agent-pairing/not-a-uuid",
      origin + "/share/" + id,
    ] {
      XCTAssertFalse(AgentPairingLinkPolicy.accepts(URL(string: candidate), origin: origin), candidate)
    }
  }

  func testBrowsingActivityForPairingIsNotTreatedAsAShareLink() {
    let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
    activity.webpageURL = URL(string: origin + "/agent-pairing/" + id)
    XCTAssertTrue(AgentPairingLinkPolicy.accepts(activity, origin: origin))
    let other = NSUserActivity(activityType: "io.palladin.other")
    other.webpageURL = activity.webpageURL
    XCTAssertFalse(AgentPairingLinkPolicy.accepts(other, origin: origin))
  }
}
