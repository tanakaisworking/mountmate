//  Created by homielab.com

import Foundation

/// What one widget lists and shows: its settings (`DrivesWidgetConfiguration`)
/// without App Intents types, so the rules below are plain values to test.
struct WidgetDisplayOptions: Equatable, Sendable {
  enum Selection: Equatable, Sendable {
    case all
    /// Volumes pinned in the menu.
    case pinnedOnly
    /// These `WidgetItem.id`s, whatever their group.
    case chosen([String])
  }

  enum SortOrder: Sendable {
    /// The order of the menu: pinned volumes first.
    case menu
    case name
    case mostUsed
    case leastFree
  }

  enum AlmostFull: Equatable, Sendable {
    /// MountMate's low-space setting (`WidgetItem.isAlmostFull`).
    case appSetting
    case percent(Int)
    case never
  }

  enum AlertColor: Sendable {
    case orange
    case red
    case yellow
  }

  var selection: Selection = .all
  /// Groups listed by `.all` and `.pinnedOnly`.
  var sources: Set<WidgetItem.Source> = [.external, .network, .cloud, .nearbyServer]
  var sortOrder: SortOrder = .menu
  var showsUsage = true
  var showsFreeSpace = true
  var showsTotalSize = false
  var showsType = false
  var almostFull: AlmostFull = .appSetting
  var almostFullColor: AlertColor = .orange
  var showsMountButtons = true
  var showsEjectButtons = true
}

/// Decides what a widget lists, in which order, and which rows are almost
/// full, from the snapshot the app wrote and the widget's settings.
enum WidgetDisplayRules {
  /// The items of `snapshot` the widget lists, in display order.
  static func items(in snapshot: WidgetSnapshot, options: WidgetDisplayOptions) -> [WidgetItem] {
    sorted(snapshot.items.filter { isListed($0, options: options) }, by: options.sortOrder)
  }

  /// Ignored volumes never reach the snapshot (the app leaves them out), so
  /// no setting can list them.
  static func isListed(_ item: WidgetItem, options: WidgetDisplayOptions) -> Bool {
    switch options.selection {
    case .all:
      return options.sources.contains(item.resolvedSource)
    case .pinnedOnly:
      return item.pinRank != nil && options.sources.contains(item.resolvedSource)
    case .chosen(let ids):
      return ids.contains(item.id)
    }
  }

  /// Items without the value sorted by (unmounted, or a share that reports
  /// no size) come last; ties keep the menu order.
  static func sorted(_ items: [WidgetItem], by order: WidgetDisplayOptions.SortOrder)
    -> [WidgetItem]
  {
    func before(_ left: WidgetItem, _ right: WidgetItem) -> Bool? {
      switch order {
      case .menu:
        return nil
      case .name:
        let result = left.name.localizedStandardCompare(right.name)
        return result == .orderedSame ? nil : result == .orderedAscending
      case .mostUsed:
        return smallerFirst(left.usedFraction.map { -$0 }, right.usedFraction.map { -$0 })
      case .leastFree:
        return smallerFirst(left.freeBytes, right.freeBytes)
      }
    }
    return items.enumerated().sorted { lhs, rhs in
      before(lhs.element, rhs.element) ?? (lhs.offset < rhs.offset)
    }.map(\.element)
  }

  /// Whether `left` comes first: smaller first, nil last; nil when
  /// they compare equal.
  private static func smallerFirst<T: Comparable>(_ left: T?, _ right: T?) -> Bool? {
    switch (left, right) {
    case (let left?, let right?): return left == right ? nil : left < right
    case (.some, nil): return true
    case (nil, .some): return false
    case (nil, nil): return nil
    }
  }

  static func isAlmostFull(_ item: WidgetItem, options: WidgetDisplayOptions) -> Bool {
    switch options.almostFull {
    case .appSetting:
      return item.isAlmostFull
    case .never:
      return false
    case .percent(let percent):
      guard item.canWarn == true, let used = item.usedFraction else { return false }
      // The half percent of slack of LowSpaceRules: 89.6% shows as "90%".
      return used >= Double(percent) / 100 - 0.005
    }
  }

  /// Names listed more than once (shares of the same name on two servers):
  /// their rows also show the server.
  static func repeatedNames(in items: [WidgetItem]) -> Set<String> {
    var seen = Set<String>()
    return Set(items.map(\.name).filter { !seen.insert($0).inserted })
  }

  /// Whether a widget can list servers found on the network, so the app
  /// browses for them: with All and the group on, or with a server picked
  /// one by one. Pinned Only lists none (servers cannot be pinned).
  static func listsNearbyServers(
    _ selection: WidgetDisplayOptions.Selection, showsGroup: Bool
  ) -> Bool {
    switch selection {
    case .all: return showsGroup
    case .pinnedOnly: return false
    case .chosen(let ids):
      return ids.contains { $0.hasPrefix("\(WidgetItem.Kind.server.rawValue):") }
    }
  }
}
