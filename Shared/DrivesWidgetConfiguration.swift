//  Created by homielab.com

import AppIntents
import Foundation

/// The settings of one widget, changed with Edit Widget. Each placed widget
/// has its own. Read by the widget extension, and by the app to list the
/// placed widgets in Settings.
@available(macOS 14.0, *)
struct DrivesWidgetConfiguration: WidgetConfigurationIntent {
  static var title: LocalizedStringResource = "MountMate Widget"
  static var isDiscoverable = false

  @Parameter(title: "Show", default: .all) var selection: WidgetSelectionChoice
  @Parameter(title: "Drives and Shares") var chosen: [WidgetItemEntity]?
  @Parameter(title: "External Drives", default: true) var showsExternal: Bool
  @Parameter(title: "Network Shares", default: true) var showsNetwork: Bool
  @Parameter(title: "Cloud Storage", default: true) var showsCloud: Bool
  @Parameter(title: "Servers on This Network", default: true) var showsNearbyServers: Bool
  @Parameter(title: "Startup Disk", default: false) var showsStartupDisk: Bool
  @Parameter(title: "Sort By", default: .menu) var sortOrder: WidgetSortChoice
  @Parameter(title: "Usage", default: true) var showsUsage: Bool
  @Parameter(title: "Free Space", default: true) var showsFreeSpace: Bool
  @Parameter(title: "Total Size", default: false) var showsTotalSize: Bool
  @Parameter(title: "Type", default: false) var showsType: Bool
  @Parameter(title: "Almost Full From", default: .appSetting)
  var almostFull: WidgetAlmostFullChoice
  @Parameter(title: "Almost Full Color", default: .orange) var almostFullColor: WidgetColorChoice
  @Parameter(title: "Mount and Unmount Buttons", default: true) var showsMountButtons: Bool
  @Parameter(title: "Eject Buttons", default: true) var showsEjectButtons: Bool

  /// The group switches only apply to All and Pinned Only, so they are
  /// hidden while items are picked one by one.
  static var parameterSummary: some ParameterSummary {
    When(\.$selection, .equalTo, .chosen) {
      Summary {
        \.$selection
        \.$chosen
        \.$sortOrder
        \.$showsUsage
        \.$showsFreeSpace
        \.$showsTotalSize
        \.$showsType
        \.$almostFull
        \.$almostFullColor
        \.$showsMountButtons
        \.$showsEjectButtons
      }
    } otherwise: {
      Summary {
        \.$selection
        \.$showsExternal
        \.$showsNetwork
        \.$showsCloud
        \.$showsNearbyServers
        \.$showsStartupDisk
        \.$sortOrder
        \.$showsUsage
        \.$showsFreeSpace
        \.$showsTotalSize
        \.$showsType
        \.$almostFull
        \.$almostFullColor
        \.$showsMountButtons
        \.$showsEjectButtons
      }
    }
  }

  init() {}

  /// See `WidgetDisplayRules.listsNearbyServers`.
  var listsNearbyServers: Bool {
    WidgetDisplayRules.listsNearbyServers(
      selection.selection(chosen: chosen ?? []), showsGroup: showsNearbyServers)
  }

  var options: WidgetDisplayOptions {
    var sources = Set<WidgetItem.Source>()
    if showsExternal { sources.insert(.external) }
    if showsNetwork { sources.insert(.network) }
    if showsCloud { sources.insert(.cloud) }
    if showsNearbyServers { sources.insert(.nearbyServer) }
    if showsStartupDisk { sources.insert(.startupDisk) }
    return WidgetDisplayOptions(
      selection: selection.selection(chosen: chosen ?? []), sources: sources,
      sortOrder: sortOrder.order, showsUsage: showsUsage, showsFreeSpace: showsFreeSpace,
      showsTotalSize: showsTotalSize, showsType: showsType, almostFull: almostFull.setting,
      almostFullColor: almostFullColor.color, showsMountButtons: showsMountButtons,
      showsEjectButtons: showsEjectButtons)
  }
}

@available(macOS 14.0, *)
enum WidgetSelectionChoice: String, AppEnum {
  case all
  case pinnedOnly
  case chosen

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
  static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .all: "All",
    .pinnedOnly: "Pinned Only",
    .chosen: "Selected",
  ]

  func selection(chosen: [WidgetItemEntity]) -> WidgetDisplayOptions.Selection {
    switch self {
    case .all: return .all
    case .pinnedOnly: return .pinnedOnly
    case .chosen: return .chosen(chosen.map(\.id))
    }
  }
}

@available(macOS 14.0, *)
enum WidgetSortChoice: String, AppEnum {
  case menu
  case name
  case mostUsed
  case leastFree

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Sort By"
  static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .menu: "Menu Order",
    .name: "Name",
    .mostUsed: "Most Used",
    .leastFree: "Least Free Space",
  ]

  var order: WidgetDisplayOptions.SortOrder {
    switch self {
    case .menu: return .menu
    case .name: return .name
    case .mostUsed: return .mostUsed
    case .leastFree: return .leastFree
    }
  }
}

/// The percentages of MountMate's own setting (`LowSpaceRules.percentChoices`).
@available(macOS 14.0, *)
enum WidgetAlmostFullChoice: String, AppEnum {
  case appSetting
  case percent80
  case percent90
  case percent95
  case never

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Almost Full From"
  static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .appSetting: "Same as Settings",
    .percent80: "80%",
    .percent90: "90%",
    .percent95: "95%",
    .never: "Never",
  ]

  var setting: WidgetDisplayOptions.AlmostFull {
    switch self {
    case .appSetting: return .appSetting
    case .percent80: return .percent(80)
    case .percent90: return .percent(90)
    case .percent95: return .percent(95)
    case .never: return .never
    }
  }
}

@available(macOS 14.0, *)
enum WidgetColorChoice: String, AppEnum {
  case orange
  case red
  case yellow

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Almost Full Color"
  static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
    .orange: "Orange",
    .red: "Red",
    .yellow: "Yellow",
  ]

  var color: WidgetDisplayOptions.AlertColor {
    switch self {
    case .orange: return .orange
    case .red: return .red
    case .yellow: return .yellow
    }
  }
}

/// A row the widget can list, picked in Edit Widget. Its ID is
/// `WidgetItem.id`.
@available(macOS 14.0, *)
struct WidgetItemEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Drive or Share"
  static var defaultQuery = WidgetItemQuery()

  let id: String
  let name: String
  let detail: String?

  init(item: WidgetItem) {
    id = item.id
    name = item.name
    let parts = [item.typeText, item.serverText].compactMap { $0 }
    detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// A picked item that is not connected now (a drive unplugged): kept, so
  /// it shows again when it comes back. Named after the end of its ID: the
  /// volume name, or the folder of a share connected in Finder.
  init(missingID id: String) {
    self.id = id
    let end = id.split(separator: ":").last.map(String.init) ?? id
    name = (end as NSString).lastPathComponent
    detail = nil
  }

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)", subtitle: detail.map { "\($0)" })
  }
}

/// The rows of the last snapshot the app wrote.
@available(macOS 14.0, *)
struct WidgetItemQuery: EntityQuery {
  func entities(for identifiers: [String]) async throws -> [WidgetItemEntity] {
    let items = WidgetStore.readSnapshot()?.items ?? []
    return identifiers.map { id in
      items.first { $0.id == id }.map(WidgetItemEntity.init(item:))
        ?? WidgetItemEntity(missingID: id)
    }
  }

  func suggestedEntities() async throws -> [WidgetItemEntity] {
    (WidgetStore.readSnapshot()?.items ?? []).map(WidgetItemEntity.init(item:))
  }
}
