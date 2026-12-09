//  Created by homielab.com

import XCTest

@testable import MountMate

/// What one widget lists, in which order and which rows are almost full,
/// from its settings (Edit Widget).
final class WidgetDisplayRulesTests: XCTestCase {
  private func item(
    _ name: String, source: WidgetItem.Source, used: Double? = nil, free: Int64? = nil,
    pinRank: Int? = nil, mounted: Bool = true, almostFull: Bool = false, canWarn: Bool = true
  ) -> WidgetItem {
    let kinds: [WidgetItem.Source: WidgetItem.Kind] = [
      .network: .share, .cloud: .cloud, .nearbyServer: .server,
    ]
    return WidgetItem(
      kind: kinds[source] ?? .volume, target: name, name: name,
      isMounted: mounted, usedFraction: used, freeText: nil, isAlmostFull: almostFull,
      canToggle: true, canEject: source == .external, source: source, freeBytes: free,
      pinRank: pinRank, canWarn: canWarn)
  }

  private lazy var snapshot = WidgetSnapshot(items: [
    item("Macintosh HD", source: .startupDisk, used: 0.87, free: 61),
    item("Backup", source: .external, used: 0.93, free: 140, pinRank: 1),
    item("photos", source: .external, used: 0.41, free: 1200, pinRank: 0),
    item("Card", source: .external, mounted: false),
    item("NAS", source: .network, used: 0.5, free: 500),
    item("WebDAV", source: .network),
    item("Drive", source: .cloud),
    item("Server", source: .nearbyServer, mounted: false),
  ])

  private func names(_ options: WidgetDisplayOptions) -> [String] {
    WidgetDisplayRules.items(in: snapshot, options: options).map(\.name)
  }

  func testDefaultListsAllButTheStartupDiskInMenuOrder() {
    XCTAssertEqual(
      names(WidgetDisplayOptions()),
      ["Backup", "photos", "Card", "NAS", "WebDAV", "Drive", "Server"])
  }

  func testGroupSwitches() {
    XCTAssertEqual(
      names(WidgetDisplayOptions(sources: [.network])), ["NAS", "WebDAV"])
    XCTAssertEqual(names(WidgetDisplayOptions(sources: [.cloud])), ["Drive"])
    XCTAssertEqual(names(WidgetDisplayOptions(sources: [.nearbyServer])), ["Server"])
    XCTAssertEqual(
      names(WidgetDisplayOptions(sources: [.startupDisk, .external])),
      ["Macintosh HD", "Backup", "photos", "Card"])
    XCTAssertEqual(names(WidgetDisplayOptions(sources: [])), [])
  }

  /// The app browses for servers only for a widget that can list them.
  func testServersAreBrowsedOnlyForAWidgetThatCanListThem() {
    XCTAssertTrue(WidgetDisplayRules.listsNearbyServers(.all, showsGroup: true))
    XCTAssertFalse(WidgetDisplayRules.listsNearbyServers(.all, showsGroup: false))
    XCTAssertFalse(WidgetDisplayRules.listsNearbyServers(.pinnedOnly, showsGroup: true))
    XCTAssertTrue(
      WidgetDisplayRules.listsNearbyServers(
        .chosen(["volume:Backup", "server:smb/Office NAS"]), showsGroup: false))
    XCTAssertFalse(
      WidgetDisplayRules.listsNearbyServers(.chosen(["share:NAS", "cloud:/x"]), showsGroup: true))
  }

  /// Only volumes can be pinned in the menu, so shares never show here.
  func testPinnedOnlyListsPinnedVolumesOfTheShownGroups() {
    XCTAssertEqual(names(WidgetDisplayOptions(selection: .pinnedOnly)), ["Backup", "photos"])
    XCTAssertEqual(
      names(WidgetDisplayOptions(selection: .pinnedOnly, sources: [.network])), [])
  }

  /// Picked items show whatever their group; one that is not connected
  /// (unknown ID) is skipped.
  func testChosenItemsIgnoreTheGroupSwitches() {
    let options = WidgetDisplayOptions(
      selection: .chosen(["share:WebDAV", "volume:Macintosh HD", "volume:Gone"]), sources: [])
    XCTAssertEqual(names(options), ["Macintosh HD", "WebDAV"])
  }

  func testSortByName() {
    XCTAssertEqual(
      names(WidgetDisplayOptions(sortOrder: .name)),
      ["Backup", "Card", "Drive", "NAS", "photos", "Server", "WebDAV"])
  }

  /// Rows without usage (unmounted, a share that reports no size, a cloud
  /// folder, a server) go last, in menu order.
  func testSortByMostUsedPutsUnknownUsageLast() {
    XCTAssertEqual(
      names(WidgetDisplayOptions(sortOrder: .mostUsed)),
      ["Backup", "NAS", "photos", "Card", "WebDAV", "Drive", "Server"])
  }

  func testSortByLeastFreeSpacePutsUnknownLast() {
    XCTAssertEqual(
      names(
        WidgetDisplayOptions(sources: [.startupDisk, .external, .network], sortOrder: .leastFree)),
      ["Macintosh HD", "Backup", "NAS", "photos", "Card", "WebDAV"])
  }

  func testAlmostFullFollowsTheAppSettingByDefault() {
    let flagged = item("A", source: .external, used: 0.5, almostFull: true)
    XCTAssertTrue(WidgetDisplayRules.isAlmostFull(flagged, options: WidgetDisplayOptions()))
    XCTAssertFalse(
      WidgetDisplayRules.isAlmostFull(flagged, options: WidgetDisplayOptions(almostFull: .never)))
  }

  /// The widget's own percentage, with the half percent of slack of the
  /// menu: 79.6% shows as "80%".
  func testOwnThreshold() {
    let options = WidgetDisplayOptions(almostFull: .percent(80))
    XCTAssertTrue(
      WidgetDisplayRules.isAlmostFull(item("A", source: .external, used: 0.796), options: options))
    XCTAssertFalse(
      WidgetDisplayRules.isAlmostFull(item("B", source: .external, used: 0.79), options: options))
    // Read-only, muted or of unknown size: never warns (`canWarn` false or missing).
    XCTAssertFalse(
      WidgetDisplayRules.isAlmostFull(
        item("C", source: .network, used: 0.99, canWarn: false), options: options))
    XCTAssertFalse(
      WidgetDisplayRules.isAlmostFull(item("D", source: .network), options: options))
  }

  func testRepeatedNames() {
    let items = [
      item("Public", source: .network), item("Public", source: .network),
      item("共有フォルダ", source: .network),
    ]
    XCTAssertEqual(WidgetDisplayRules.repeatedNames(in: items), ["Public"])
  }

  /// A snapshot written before widget settings existed still decodes, and
  /// its rows fall in the right group.
  func testSnapshotWithoutTheNewFieldsDecodes() throws {
    let json = """
      {"items":[{"kind":"share","target":"T","name":"NAS","isMounted":true,
      "usedFraction":0.5,"freeText":"1 GB","isAlmostFull":false,"canToggle":true,
      "canEject":false}]}
      """
    let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
    XCTAssertEqual(snapshot.items.first?.resolvedSource, .network)
    XCTAssertNil(snapshot.items.first?.pinRank)
    XCTAssertEqual(WidgetDisplayRules.items(in: snapshot, options: .init()).count, 1)
  }
}
