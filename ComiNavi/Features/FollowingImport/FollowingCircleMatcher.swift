import Foundation

struct FollowingCircleMatch: Sendable {
  let publicCircleID: Int
  let circle: CirclemsDataSchema.ComiketCircleWC
  let account: FollowingAccount
}

struct FollowingImportedCircle: Identifiable, Sendable {
  let circles: [CirclemsDataSchema.ComiketCircleWC]
  let publicCircleIDsByCatalogID: [Int: Int]
  let sources: [ImportedCircleSource]

  var id: Int { publicCircleIDsByCatalogID.values.min() ?? circles[0].id }
  var circle: CirclemsDataSchema.ComiketCircleWC { circles[0] }
  var isCombinedAB: Bool { circles.count == 2 }
}

/// The catalog's circles by the X handles in their links. Reading every
/// circle's links is the slow part of matching, so a search builds this once
/// and each page of follows only looks its handles up.
struct FollowingCircleHandleIndex: Sendable {
  private struct Entry: Sendable {
    /// The circle's place in catalog order, then the handle's place among
    /// the circle's links: matches come out in this order.
    let circleOrder: Int
    let handleOrder: Int
    let publicCircleID: Int
    let circle: CirclemsDataSchema.ComiketCircleWC
  }

  private let entriesByHandle: [String: [Entry]]

  init(
    circles: [CirclemsDataSchema.ComiketCircleWC],
    extensions: [CirclemsDataSchema.ComiketCircleExtend]
  ) {
    let extensionByCircleID = Dictionary(
      extensions.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    var entries: [String: [Entry]] = [:]
    for (circleOrder, circle) in circles.enumerated() {
      guard let extensionRecord = extensionByCircleID[circle.id] else { continue }
      let handles = FollowingCircleMatcher.xHandles(circle: circle, extensionRecord: extensionRecord)
      for (handleOrder, handle) in handles.enumerated() {
        entries[handle, default: []].append(Entry(
          circleOrder: circleOrder,
          handleOrder: handleOrder,
          publicCircleID: extensionRecord.WCId,
          circle: circle
        ))
      }
    }
    entriesByHandle = entries
  }

  /// One match per circle and account, in catalog order.
  func match(accounts: [FollowingAccount]) -> [FollowingCircleMatch] {
    var found: [(entry: Entry, accountOrder: Int, account: FollowingAccount)] = []
    for (accountOrder, account) in accounts.enumerated() {
      for entry in entriesByHandle[account.userName.lowercased()] ?? [] {
        found.append((entry, accountOrder, account))
      }
    }
    found.sort {
      ($0.entry.circleOrder, $0.entry.handleOrder, $0.accountOrder)
        < ($1.entry.circleOrder, $1.entry.handleOrder, $1.accountOrder)
    }
    var matchedSources: Set<String> = []
    return found.compactMap { item in
      guard matchedSources.insert("\(item.entry.publicCircleID):\(item.account.id)").inserted
      else { return nil }
      return FollowingCircleMatch(
        publicCircleID: item.entry.publicCircleID,
        circle: item.entry.circle,
        account: item.account
      )
    }
  }
}

enum FollowingCircleMatcher {
  static func match(
    accounts: [FollowingAccount],
    circles: [CirclemsDataSchema.ComiketCircleWC],
    extensions: [CirclemsDataSchema.ComiketCircleExtend]
  ) -> [FollowingCircleMatch] {
    FollowingCircleHandleIndex(circles: circles, extensions: extensions).match(accounts: accounts)
  }

  static func resolveImportedCircles(
    sources: [ImportedCircleSource],
    circles: [CirclemsDataSchema.ComiketCircleWC],
    extensions: [CirclemsDataSchema.ComiketCircleExtend]
  ) -> [FollowingImportedCircle] {
    let sourcesByPublicID = Dictionary(grouping: sources, by: \.publicCircleID)
    let extensionByCircleID = Dictionary(
      extensions.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    let importedCircles = circles.filter { circle in
      extensionByCircleID[circle.id].map { sourcesByPublicID[$0.WCId] != nil } ?? false
    }
    let groups = CatalogCirclePairing.groups(
      circles: importedCircles,
      extensionsByCircleID: extensionByCircleID
    )

    return groups.compactMap { members in
      var publicIDsByCatalogID: [Int: Int] = [:]
      var groupSourcesByTwitterUserID: [String: ImportedCircleSource] = [:]
      for member in members {
        guard let publicID = extensionByCircleID[member.id]?.WCId else { continue }
        publicIDsByCatalogID[member.id] = publicID
        for source in sourcesByPublicID[publicID] ?? [] {
          groupSourcesByTwitterUserID[source.twitterUserID] = source
        }
      }
      guard !publicIDsByCatalogID.isEmpty else { return nil }
      return FollowingImportedCircle(
        circles: members,
        publicCircleIDsByCatalogID: publicIDsByCatalogID,
        sources: groupSourcesByTwitterUserID.values.sorted {
          ($0.twitterDisplayName.lowercased(), $0.twitterUserID)
            < ($1.twitterDisplayName.lowercased(), $1.twitterUserID)
        }
      )
    }
  }

  static func xHandles(
    circle: CirclemsDataSchema.ComiketCircleWC,
    extensionRecord: CirclemsDataSchema.ComiketCircleExtend
  ) -> [String] {
    CircleExternalLinkNormalizer.links(
      circle: circle,
      extensionRecord: extensionRecord,
      enrichmentProfileURL: nil
    )
    .filter { $0.kind == .xProfile }
    .compactMap { $0.url.pathComponents.dropFirst().first?.lowercased() }
  }
}
