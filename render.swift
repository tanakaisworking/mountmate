// swiftc -target arm64-apple-macos14 -o render render.swift Shared/WidgetShared.swift Shared/WidgetDisplayRules.swift Shared/DrivesWidgetConfiguration.swift MountMateWidget/WidgetViews.swift MountMateWidget/MountMateWidget.swift MountMate/Views/Components/CircularProgressRing.swift
// ./render <output folder> <snapshot.json>
import AppKit
import SwiftUI
import WidgetKit

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
let snapshot = try! JSONDecoder().decode(
  WidgetSnapshot.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))

struct Variant {
  let name: String
  let family: WidgetFamily
  var options = WidgetDisplayOptions()
  var dark = false
  var snapshot: WidgetSnapshot? = nil
}

func size(_ family: WidgetFamily) -> CGSize {
  switch family {
  case .systemSmall: return CGSize(width: 170, height: 170)
  case .systemMedium: return CGSize(width: 364, height: 170)
  default: return CGSize(width: 364, height: 382)
  }
}

@MainActor func render(_ v: Variant) {
  let view = DrivesListView(
    entry: DrivesEntry(date: Date(), snapshot: v.snapshot ?? snapshot, options: v.options),
    family: v.family
  )
  .padding(16)
  .frame(width: size(v.family).width, height: size(v.family).height)
  .background(
    RoundedRectangle(cornerRadius: 22).fill(v.dark ? Color(white: 0.17) : Color(white: 0.95)))
  .environment(\.colorScheme, v.dark ? .dark : .light)
  let renderer = ImageRenderer(content: view)
  renderer.scale = 2
  guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
    let rep = NSBitmapImageRep(data: tiff),
    let png = rep.representation(using: .png, properties: [:])
  else { print("failed \(v.name)"); return }
  try! png.write(to: outDir.appendingPathComponent(v.name + ".png"))
  print("wrote \(v.name)")
}

let all: Set<WidgetItem.Source> = [.startupDisk, .external, .network]
let variants: [Variant] = [
  Variant(name: "01-default-small", family: .systemSmall),
  Variant(name: "02-default-medium", family: .systemMedium),
  Variant(name: "03-default-large", family: .systemLarge),
  Variant(name: "04-default-large-dark", family: .systemLarge, dark: true),
  Variant(
    name: "05-network-only-least-free-total-type-large", family: .systemLarge,
    options: WidgetDisplayOptions(
      sources: [.network], sortOrder: .leastFree, showsTotalSize: true, showsType: true)),
  Variant(
    name: "06-pinned-only-medium", family: .systemMedium,
    options: WidgetDisplayOptions(selection: .pinnedOnly)),
  Variant(
    name: "07-chosen-items-medium", family: .systemMedium,
    options: WidgetDisplayOptions(
      selection: .chosen(["share:s4", "share:s5", "volume:startup-disk"]), sources: [])),
  Variant(
    name: "08-all-groups-most-used-80-red-large", family: .systemLarge,
    options: WidgetDisplayOptions(
      sources: all, sortOrder: .mostUsed, almostFull: .percent(80), almostFullColor: .red)),
  Variant(
    name: "09-no-buttons-free-only-medium", family: .systemMedium,
    options: WidgetDisplayOptions(
      sources: all, sortOrder: .name, showsUsage: false, showsMountButtons: false,
      showsEjectButtons: false)),
  Variant(
    name: "10-startup-disk-small-yellow-95", family: .systemSmall,
    options: WidgetDisplayOptions(
      sources: [.startupDisk, .external], almostFull: .percent(95), almostFullColor: .yellow)),
  Variant(
    name: "11-nothing-to-show-small", family: .systemSmall,
    options: WidgetDisplayOptions(selection: .pinnedOnly, sources: [.network])),
  Variant(name: "12-no-snapshot-small", family: .systemSmall, snapshot: nil),
]

MainActor.assumeIsolated {
  for variant in variants { render(variant) }
}

