//  Created by homielab.com

import AppIntents
import SwiftUI
import WidgetKit

/// The MountMate widgets on the desktop, each with what it shows, and where
/// to change them: every widget has its own settings (Edit Widget).
struct WidgetSettingsSection: View {
  private struct PlacedWidget: Identifiable {
    let id: Int
    let size: LocalizedStringKey
    let summary: String
  }

  @State private var widgets: [PlacedWidget] = []

  var body: some View {
    Section {
      if widgets.isEmpty {
        Text("No MountMate widget on the desktop.")
          .foregroundStyle(.secondary)
      }
      ForEach(widgets) { widget in
        LabeledContent(widget.size) {
          Text(widget.summary)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.trailing)
        }
      }
      Text(
        "To add a widget, right-click the desktop and choose Edit Widgets. To change one, right-click it and choose Edit Widget."
      )
      .font(.caption)
      .foregroundStyle(.secondary)
    } header: {
      Label("Widgets", systemImage: "square.grid.2x2")
    }
    .onAppear(perform: refresh)
  }

  private func refresh() {
    WidgetCenter.shared.getCurrentConfigurations { result in
      guard case .success(let infos) = result else { return }
      let placed = infos.filter { $0.kind == WidgetStore.widgetKind }.enumerated().map {
        index, info in
        PlacedWidget(id: index, size: Self.size(info.family), summary: Self.summary(of: info))
      }
      DispatchQueue.main.async { widgets = placed }
    }
  }

  private static func size(_ family: WidgetFamily) -> LocalizedStringKey {
    switch family {
    case .systemSmall: return "Small"
    case .systemMedium: return "Medium"
    default: return "Large"
    }
  }

  /// "All · External Drives, Network Shares · Least Free Space".
  private static func summary(of info: WidgetInfo) -> String {
    guard #available(macOS 14.0, *),
      let configuration = info.widgetConfigurationIntent(of: DrivesWidgetConfiguration.self)
    else { return "" }
    var parts = [title(of: configuration.selection)]
    if configuration.selection != .chosen {
      let groups = [
        (configuration.showsExternal, "External Drives"),
        (configuration.showsNetwork, "Network Shares"),
        (configuration.showsStartupDisk, "Startup Disk"),
      ]
      parts.append(
        groups.filter(\.0).map { NSLocalizedString($0.1, comment: "") }.joined(separator: ", "))
    }
    parts.append(title(of: configuration.sortOrder))
    return parts.filter { !$0.isEmpty }.joined(separator: " · ")
  }

  @available(macOS 14.0, *)
  private static func title<Choice: AppEnum>(of choice: Choice) -> String {
    String(localized: Choice.caseDisplayRepresentations[choice]?.title ?? "")
  }
}
