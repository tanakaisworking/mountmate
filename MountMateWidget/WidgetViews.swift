//  Created by homielab.com

import AppIntents
import SwiftUI
import WidgetKit

struct DrivesWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: DrivesEntry

  var body: some View {
    DrivesListView(entry: entry, family: family)
  }
}

/// The widget's content for one size.
struct DrivesListView: View {
  let entry: DrivesEntry
  let family: WidgetFamily

  private var maxRows: Int {
    switch family {
    case .systemSmall: return 2
    case .systemMedium: return 3
    default: return 6
    }
  }

  var body: some View {
    let listed = entry.snapshot.map { WidgetDisplayRules.items(in: $0, options: entry.options) }
    if let listed, !listed.isEmpty {
      // From every listed item, so a name repeated below the last row still counts.
      let repeatedNames = WidgetDisplayRules.repeatedNames(in: listed)
      VStack(alignment: .leading, spacing: family == .systemSmall ? 10 : 6) {
        ForEach(listed.prefix(maxRows)) { item in
          WidgetItemRow(
            item: item, options: entry.options, isCompact: family == .systemSmall,
            showsEject: family != .systemSmall && entry.options.showsEjectButtons,
            showsServer: repeatedNames.contains(item.name))
        }
        Spacer(minLength: 0)
      }
    } else {
      Text(WidgetText.localized(emptyMessage))
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var emptyMessage: String {
    guard let snapshot = entry.snapshot else { return "Open MountMate to see your drives." }
    return snapshot.items.isEmpty
      ? "No drives or network shares" : "Nothing to show. Right-click to edit the widget."
  }
}

struct WidgetItemRow: View {
  let item: WidgetItem
  let options: WidgetDisplayOptions
  /// Small widget: the ring alone shows the usage, so the free space fits.
  let isCompact: Bool
  let showsEject: Bool
  /// Another listed row has the same name.
  let showsServer: Bool

  private var isAlmostFull: Bool { WidgetDisplayRules.isAlmostFull(item, options: options) }

  private var alertColor: Color {
    switch options.almostFullColor {
    case .orange: return .orange
    case .red: return .red
    case .yellow: return .yellow
    }
  }

  private var usageColor: Color {
    guard let used = item.usedFraction else { return .secondary }
    if isAlmostFull { return alertColor }
    // With the widget's own threshold, only that threshold colors the ring;
    // otherwise it follows the menu's ring.
    return options.almostFull == .appSetting
      ? CircularProgressRing.usageColor(for: used) : .accentColor
  }

  /// The values the settings turn on, "93% · 140 GB free · 2 TB · SMB".
  private var detail: String {
    var parts: [String] = []
    if item.isMounted {
      if options.showsUsage, !isCompact, let used = item.usedFraction {
        parts.append(used.formatted(.percent.precision(.fractionLength(0))))
      }
      if options.showsFreeSpace, let free = item.freeText {
        parts.append(String(format: WidgetText.localized("%@ free"), free))
      }
      if options.showsTotalSize, let total = item.totalText {
        parts.append(String(format: WidgetText.localized("%@ total"), total))
      }
      if options.showsType, let type = item.typeText {
        parts.append(type)
      }
    }
    if parts.isEmpty {
      parts.append(WidgetText.localized(item.isMounted ? "Mounted" : "Not Mounted"))
    }
    if showsServer, let server = item.serverText {
      parts.append(server)
    }
    return parts.joined(separator: " · ")
  }

  private var symbol: String {
    switch item.resolvedSource {
    case .external: return "externaldrive"
    case .network: return "server.rack"
    case .startupDisk: return "internaldrive"
    case .cloud: return "cloud"
    case .nearbyServer: return "network"
    }
  }

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if options.showsUsage, let used = item.usedFraction {
          CircularProgressRing(progress: used, color: usageColor, lineWidth: 4)
            .padding(2)
        } else {
          Image(systemName: symbol)
            .font(.system(size: 14))
            .foregroundStyle(
              isAlmostFull ? alertColor : item.isMounted ? Color.accentColor : Color.secondary)
        }
      }
      .frame(width: 26, height: 26)
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 1) {
        Text(item.name)
          .font(.system(size: 12, weight: .semibold))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        Text(detail)
          .font(.system(size: 10))
          .foregroundStyle(isAlmostFull ? alertColor : Color.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .accessibilityElement(children: .combine)

      Spacer(minLength: 4)

      if options.showsMountButtons && item.canToggle {
        actionButton(item.isMounted ? .unmount : .mount)
      }
      if showsEject && item.canEject {
        actionButton(.eject)
      }
    }
  }

  private func actionButton(_ action: WidgetRequest.Action) -> some View {
    let symbol: String
    let title: String
    switch action {
    case .mount:
      symbol = "play.fill"
      title = WidgetText.localized("Mount")
    case .unmount:
      symbol = "stop.fill"
      title = WidgetText.localized("Unmount")
    case .eject:
      symbol = "eject.fill"
      title = WidgetText.localized("Eject")
    }
    return Button(intent: WidgetActionIntent(item: item, action: action)) {
      Image(systemName: symbol)
        .font(.system(size: 10, weight: .semibold))
        .frame(width: 22, height: 22)
        .background(Circle().fill(.quaternary))
    }
    .buttonStyle(.plain)
    .help(title)
    .accessibilityLabel(Text(title))
  }
}
