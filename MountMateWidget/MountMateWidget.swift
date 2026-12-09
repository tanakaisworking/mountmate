//  Created by homielab.com

import SwiftUI
import WidgetKit

struct DrivesEntry: TimelineEntry {
  let date: Date
  /// Nil until the app has written its first snapshot.
  let snapshot: WidgetSnapshot?
  /// This widget's settings (Edit Widget).
  var options = WidgetDisplayOptions()
}

/// Reads what the app wrote; never touches a disk or a server, so a hung
/// share cannot hang the widget.
struct DrivesProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> DrivesEntry {
    DrivesEntry(date: Date(), snapshot: .sample)
  }

  func snapshot(for configuration: DrivesWidgetConfiguration, in context: Context) async
    -> DrivesEntry
  {
    let snapshot = WidgetStore.readSnapshot()
    return DrivesEntry(
      date: Date(), snapshot: context.isPreview ? snapshot ?? .sample : snapshot,
      options: configuration.options)
  }

  /// The app reloads the widget whenever what it shows changes, and macOS
  /// whenever its settings change.
  func timeline(for configuration: DrivesWidgetConfiguration, in context: Context) async
    -> Timeline<DrivesEntry>
  {
    // The app browses for servers only while a widget lists them, and this
    // runs after a widget's settings changed.
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(),
      CFNotificationName(WidgetStore.widgetDrawn as CFString), nil, nil, true)
    let entry = DrivesEntry(
      date: Date(), snapshot: WidgetStore.readSnapshot(), options: configuration.options)
    return Timeline(entries: [entry], policy: .never)
  }
}

struct DrivesWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: WidgetStore.widgetKind, intent: DrivesWidgetConfiguration.self,
      provider: DrivesProvider()
    ) { entry in
      DrivesWidgetView(entry: entry)
        .containerBackground(.fill.tertiary, for: .widget)
    }
    .configurationDisplayName("MountMate")
    .description(
      WidgetText.localized(
        "Free space of your drives and network shares, with buttons to mount, unmount and eject them."
      )
    )
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}

/// The app's own strings, read from MountMate.app. The extension carries a
/// copy of Localizable.strings too, for the labels of Edit Widget.
enum WidgetText {
  static let appBundle = Bundle(url: WidgetStore.appURL) ?? .main

  static func localized(_ key: String) -> String {
    appBundle.localizedString(forKey: key, value: nil, table: nil)
  }
}

extension WidgetSnapshot {
  /// Shown in the widget gallery before the app has written anything.
  static let sample = WidgetSnapshot(items: [
    WidgetItem(
      kind: .volume, target: "Backup", name: "Backup", isMounted: true, usedFraction: 0.93,
      freeText: "140 GB", isAlmostFull: true, canToggle: true, canEject: true, source: .external,
      totalText: "2 TB", freeBytes: 140_000_000_000, typeText: "APFS", pinRank: 0, canWarn: true),
    WidgetItem(
      kind: .volume, target: "Photos", name: "Photos", isMounted: true, usedFraction: 0.41,
      freeText: "1.2 TB", isAlmostFull: false, canToggle: true, canEject: true,
      source: .external, totalText: "2 TB", freeBytes: 1_200_000_000_000, typeText: "ExFAT",
      canWarn: true),
    WidgetItem(
      kind: .share, target: "NAS", name: "NAS", isMounted: false, usedFraction: nil,
      freeText: nil, isAlmostFull: false, canToggle: true, canEject: false, source: .network,
      typeText: "SMB", serverText: "nas.local"),
  ])
}
