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
    if let snapshot = entry.snapshot, !snapshot.items.isEmpty {
      VStack(alignment: .leading, spacing: family == .systemSmall ? 10 : 6) {
        ForEach(snapshot.items.prefix(maxRows)) { item in
          WidgetItemRow(item: item, showsEject: family != .systemSmall)
        }
        Spacer(minLength: 0)
      }
    } else {
      Text(
        WidgetText.localized(
          entry.snapshot == nil
            ? "Open MountMate to see your drives." : "No drives or network shares")
      )
      .font(.callout)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

struct WidgetItemRow: View {
  let item: WidgetItem
  let showsEject: Bool

  private var usageColor: Color {
    guard let used = item.usedFraction else { return .secondary }
    // Orange like the menu row's ring when the volume is almost full.
    return item.isAlmostFull ? .orange : CircularProgressRing.usageColor(for: used)
  }

  private var detail: String {
    if let free = item.freeText {
      return String(format: WidgetText.localized("%@ free"), free)
    }
    return WidgetText.localized(item.isMounted ? "Mounted" : "Not Mounted")
  }

  var body: some View {
    HStack(spacing: 8) {
      Group {
        if let used = item.usedFraction {
          CircularProgressRing(progress: used, color: usageColor, lineWidth: 4)
            .padding(2)
        } else {
          Image(systemName: item.kind == .share ? "server.rack" : "externaldrive")
            .font(.system(size: 14))
            .foregroundStyle(item.isMounted ? Color.accentColor : Color.secondary)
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
          .foregroundStyle(item.isAlmostFull ? Color.orange : Color.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .accessibilityElement(children: .combine)

      Spacer(minLength: 4)

      if item.canToggle {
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
