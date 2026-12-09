import AppIntents
import AppKit
import Foundation
import os

/// One row of the widget: an external volume, a network share, the startup
/// disk, a cloud storage folder or a server found on the network.
struct WidgetItem: Codable, Hashable, Identifiable, Sendable {
  enum Kind: String, Codable, Sendable {
    case volume
    case share
    /// A folder in ~/Library/CloudStorage (Google Drive, OneDrive…). No buttons.
    case cloud
    /// A server announcing file sharing on the local network, not mounted.
    /// Its Mount button opens the server in Finder.
    case server
  }

  /// Which group of the widget settings lists the item.
  enum Source: String, Codable, Sendable {
    /// External drives and disk images.
    case external
    case network
    case startupDisk
    case cloud
    /// Servers found on the local network that have no saved or mounted share.
    case nearbyServer
  }

  let kind: Kind
  /// What a button sends back: `VolumeIntentPlanner.Reference.identifier`
  /// of a volume, the UUID of a share, `BrowsedShareService.id` of a server.
  let target: String
  let name: String
  let isMounted: Bool
  /// Used fraction (0…1) of a mounted volume or share whose size is known.
  let usedFraction: Double?
  /// Formatted free space ("12 GB") of a mounted volume or share.
  let freeText: String?
  /// At or above the low-space threshold (`LowSpaceRules`).
  let isAlmostFull: Bool
  /// Mount when unmounted, unmount when mounted.
  let canToggle: Bool
  let canEject: Bool

  // Read by the widget settings. Optional, so a snapshot written by an
  // earlier version still decodes.
  var source: Source? = nil
  /// Formatted total size ("2 TB") of a mounted volume or share.
  var totalText: String? = nil
  /// Free bytes of a mounted volume or share, for sorting.
  var freeBytes: Int64? = nil
  /// File system of a volume ("APFS", "ExFAT") or protocol of a share ("SMB").
  var typeText: String? = nil
  /// Server of a share, to tell apart shares with the same name.
  var serverText: String? = nil
  /// Position in the menu's pin list; nil when not pinned.
  var pinRank: Int? = nil
  /// Whether the low-space warning applies to it at all (mounted, writable,
  /// size known, not muted; see `LowSpaceRules`), whatever the threshold.
  var canWarn: Bool? = nil

  var id: String { "\(kind.rawValue):\(target)" }

  var resolvedSource: Source { source ?? (kind == .share ? .network : .external) }
}

/// Everything the widget shows, in display order.
struct WidgetSnapshot: Codable, Equatable, Sendable {
  var items: [WidgetItem]
}

/// A button pressed in the widget. The sandboxed extension cannot run
/// `diskutil`, so it writes the request and the app runs it.
struct WidgetRequest: Codable, Equatable, Sendable {
  enum Action: String, Codable, Sendable {
    case mount
    case unmount
    case eject
  }

  let kind: WidgetItem.Kind
  let target: String
  let action: Action
  let createdAt: Date

  /// A request older than this is dropped: a press made while the app was
  /// not running must not unmount a drive minutes later.
  static let lifetime: TimeInterval = 60

  func isFresh(now: Date) -> Bool {
    abs(now.timeIntervalSince(createdAt)) <= Self.lifetime
  }
}

/// Where the app and the widget extension exchange data: the App Group
/// container they share.
enum WidgetStore {
  /// Same value as `com.apple.security.application-groups` in both
  /// entitlements files.
  static let appGroupID = "TYX92DB6TA.com.hibachi.mountmate"
  static let widgetKind = "MountMateWidget"
  /// Darwin notification the extension posts after writing a request.
  static let requestPosted = "com.hibachi.mountmate.widget.request"
  /// Darwin notification the extension posts when it draws a widget, so the
  /// app reads the widget settings again (a group switched on or off).
  static let widgetDrawn = "com.hibachi.mountmate.widget.drawn"

  static let log = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.hibachi.mountmate", category: "widget")

  static var containerURL: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
  }

  static var snapshotURL: URL? {
    containerURL?.appendingPathComponent("widget-snapshot.json")
  }

  static var requestsURL: URL? {
    containerURL?.appendingPathComponent("WidgetRequests", isDirectory: true)
  }

  /// MountMate.app, also when called from the extension inside it
  /// (`MountMate.app/Contents/PlugIns/MountMateWidget.appex`).
  static var appURL: URL {
    let main = Bundle.main.bundleURL
    guard main.pathExtension == "appex" else { return main }
    return main.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  static func readSnapshot(from url: URL? = snapshotURL) -> WidgetSnapshot? {
    guard let url, let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
  }

  /// One file per request, so the extension never overwrites a request the
  /// app has not read yet.
  static func write(_ request: WidgetRequest, to folder: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("\(UUID().uuidString).json")
    try JSONEncoder().encode(request).write(to: file, options: .atomic)
  }

  /// Reads and deletes every request in `folder`, and returns the fresh
  /// ones, oldest first. An unreadable file is deleted too; what was dropped
  /// is logged.
  static func takeRequests(from folder: URL, now: Date) -> [WidgetRequest] {
    let contents =
      (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
    let files = contents.filter { $0.pathExtension == "json" }
    let requests = files.compactMap { file in
      defer { try? FileManager.default.removeItem(at: file) }
      return (try? Data(contentsOf: file)).flatMap {
        try? JSONDecoder().decode(WidgetRequest.self, from: $0)
      }
    }
    let fresh = requests.filter { $0.isFresh(now: now) }
    if fresh.count < files.count {
      log.info(
        "Dropped \(files.count - fresh.count, privacy: .public) stale or unreadable widget request(s)"
      )
    }
    return fresh.sorted { $0.createdAt < $1.createdAt }
  }
}

/// The action behind every widget button. It only hands the request to the
/// app (see `WidgetRequest`), and opens the app when it is not running.
@available(macOS 14.0, *)
struct WidgetActionIntent: AppIntent {
  static var title: LocalizedStringResource = "MountMate Widget Button"
  static var isDiscoverable = false

  @Parameter(title: "Kind") var kind: String
  @Parameter(title: "Target") var target: String
  @Parameter(title: "Action") var action: String

  init() {}

  init(item: WidgetItem, action: WidgetRequest.Action) {
    kind = item.kind.rawValue
    target = item.target
    self.action = action.rawValue
  }

  func perform() async throws -> some IntentResult {
    guard let kind = WidgetItem.Kind(rawValue: kind),
      let action = WidgetRequest.Action(rawValue: action)
    else { return .result() }
    guard let folder = WidgetStore.requestsURL else {
      WidgetStore.log.error("No App Group container: check the application-groups entitlement.")
      return .result()
    }
    let request = WidgetRequest(kind: kind, target: target, action: action, createdAt: Date())
    try WidgetStore.write(request, to: folder)
    WidgetStore.log.info(
      "\(action.rawValue, privacy: .public) request written by \(Bundle.main.bundleIdentifier ?? "?", privacy: .public)"
    )
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(WidgetStore.requestPosted as CFString), nil, nil, true)
    // The app runs the requests left from before its launch.
    let appID = Bundle(url: WidgetStore.appURL)?.bundleIdentifier ?? ""
    if NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty {
      do {
        _ = try await NSWorkspace.shared.openApplication(
          at: WidgetStore.appURL, configuration: NSWorkspace.OpenConfiguration())
      } catch {
        WidgetStore.log.error(
          "Could not open MountMate for a widget button: \(error.localizedDescription, privacy: .private)"
        )
      }
    }
    return .result()
  }
}
