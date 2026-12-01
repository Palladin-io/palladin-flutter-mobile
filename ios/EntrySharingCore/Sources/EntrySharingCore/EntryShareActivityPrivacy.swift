import CoreSpotlight
import Foundation

enum EntryShareActivityPrivacy {
  static func intercepts(_ activity: NSUserActivity) -> Bool {
    activity.activityType == NSUserActivityTypeBrowsingWeb ||
      activity.webpageURL.map(EntryShareLinkPolicy.intercepts) == true
  }

  static func scrub(_ activity: NSUserActivity) {
    activity.isEligibleForHandoff = false
    activity.isEligibleForSearch = false
    activity.isEligibleForPublicIndexing = false
    #if os(iOS)
    activity.isEligibleForPrediction = false
    #endif
    activity.webpageURL = nil
    activity.referrerURL = nil
    activity.userInfo = nil
    activity.requiredUserInfoKeys = []
    activity.title = nil
    activity.keywords = []
    activity.targetContentIdentifier = nil
    activity.persistentIdentifier = nil
    activity.contentAttributeSet = nil
    activity.invalidate()
  }
}

/// Verified browser-pairing approval links carry no secret, so they bypass
/// the Entry-share privacy ingress and continue to Flutter's app links.
enum AgentPairingLinkPolicy {
  static func accepts(_ url: URL?, origin: String) -> Bool {
    guard let link = url?.absoluteString, link.utf8.count <= 2048 else { return false }
    let id = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
    let pattern = NSRegularExpression.escapedPattern(for: origin) + "/agent-pairing/" + id
    return link.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
  }

  static func accepts(_ activity: NSUserActivity, origin: String) -> Bool {
    activity.activityType == NSUserActivityTypeBrowsingWeb &&
      accepts(activity.webpageURL, origin: origin)
  }
}
