//  Created by homielab.com

import SwiftUI
import WidgetKit

@main
struct MountMateWidgetBundle: WidgetBundle {
  var body: some Widget {
    DrivesWidget()
  }
}

struct DrivesEntry: TimelineEntry {
  let date: Date
  /// Nil until the app has written its first snapshot.
  let snapshot: WidgetSnapshot?
}

/// Reads what the app wrote; never touches a disk or a server, so a hung
/// share cannot hang the widget.
struct DrivesProvider: TimelineProvider {
  func placeholder(in context: Context) -> DrivesEntry {
    DrivesEntry(date: Date(), snapshot: .sample)
  }

  func getSnapshot(in context: Context, completion: @escaping (DrivesEntry) -> Void) {
    let snapshot = WidgetStore.readSnapshot()
    completion(
      DrivesEntry(date: Date(), snapshot: context.isPreview ? snapshot ?? .sample : snapshot))
  }

  /// The app reloads the widget whenever what it shows changes.
  func getTimeline(in context: Context, completion: @escaping (Timeline<DrivesEntry>) -> Void) {
    let entry = DrivesEntry(date: Date(), snapshot: WidgetStore.readSnapshot())
    completion(Timeline(entries: [entry], policy: .never))
  }
}

struct DrivesWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetStore.widgetKind, provider: DrivesProvider()) { entry in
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

/// The app's own strings: the extension bundles none, and the app's
/// translations sit next to it in MountMate.app.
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
      freeText: "140 GB", isAlmostFull: true, canToggle: true, canEject: true),
    WidgetItem(
      kind: .volume, target: "Photos", name: "Photos", isMounted: true, usedFraction: 0.41,
      freeText: "1.2 TB", isAlmostFull: false, canToggle: true, canEject: true),
    WidgetItem(
      kind: .share, target: "NAS", name: "NAS", isMounted: false, usedFraction: nil,
      freeText: nil, isAlmostFull: false, canToggle: true, canEject: false),
  ])
}
