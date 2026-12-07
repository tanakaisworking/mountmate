//  Created by homielab.com

import Foundation

/// Decides what the widget lists and which buttons each row gets. Pure: the
/// app builds the snapshot from its current state, so the widget never reads
/// a disk or a server itself. The buttons follow the Shortcuts rules
/// (`VolumeIntentPlanner`), which the app also uses to run them.
enum WidgetSnapshotRules {
  /// What the network side of the app knows about its shares.
  struct ShareState {
    var saved: [NetworkShare]
    /// Connected outside MountMate (Finder): mounted, not saved.
    var manual: [NetworkShare]
    var mountedIDs: Set<UUID>
    var usage: [UUID: ShareUsage]
    var readOnlyIDs: Set<UUID>
    var mountPoints: [UUID: String]
  }

  static func snapshot(
    disks: [PhysicalDisk], unverifiedDiskIDs: Set<String>, pinnedIDs: [String],
    shares: ShareState, threshold: Double?
  ) -> WidgetSnapshot {
    let items =
      volumeItems(
        disks: disks, unverifiedDiskIDs: unverifiedDiskIDs, pinnedIDs: pinnedIDs,
        threshold: threshold)
      + shareItems(shares, threshold: threshold)
    // Two volumes without a UUID and with the same name get the same ID (and
    // no buttons, see `VolumeIntentPlanner.match`): list the first one only.
    var seen = Set<String>()
    return WidgetSnapshot(items: items.filter { seen.insert($0.id).inserted })
  }

  /// Whether `request` is a button the widget showed: an item of
  /// `snapshot` (what the widget read) with that button. Anything else in the
  /// shared folder (a stale press, a file another process wrote) is not run.
  static func allows(_ request: WidgetRequest, in snapshot: WidgetSnapshot?) -> Bool {
    guard
      let item = snapshot?.items.first(where: {
        $0.kind == request.kind && $0.target == request.target
      })
    else { return false }
    switch request.action {
    case .mount: return item.canToggle && !item.isMounted
    case .unmount: return item.canToggle && item.isMounted
    case .eject: return item.canEject
    }
  }

  /// The volumes Shortcuts can act on (ordinary volumes of external disks
  /// and disk images, as in the menu), pinned ones first in pin order.
  /// Ignored volumes are already left out of `disks` by the parser.
  static func volumeItems(
    disks: [PhysicalDisk], unverifiedDiskIDs: Set<String>, pinnedIDs: [String],
    threshold: Double?
  ) -> [WidgetItem] {
    let actionable = BulkVolumeActions.actionableDisks(disks, unverifiedDiskIDs: unverifiedDiskIDs)
    let ordered =
      actionable.filter { $0.type != .diskImage } + actionable.filter { $0.type == .diskImage }
    let candidates = VolumeIntentPlanner.candidates(
      in: disks, unverifiedDiskIDs: unverifiedDiskIDs)
    let rows = ordered.flatMap { disk in
      disk.allVolumes.filter { $0.category == .user }.map { (disk: disk, volume: $0) }
    }
    let pinRank = Dictionary(
      pinnedIDs.enumerated().map { ($0.element, $0.offset) },
      uniquingKeysWith: { first, _ in first }
    )
    let sorted = rows.enumerated().sorted { lhs, rhs in
      let left = lhs.element.volume.compositeId.flatMap { pinRank[$0] } ?? Int.max
      let right = rhs.element.volume.compositeId.flatMap { pinRank[$0] } ?? Int.max
      return left == right ? lhs.offset < rhs.offset : left < right
    }
    return sorted.map(\.element).map { disk, volume in
      let reference = VolumeIntentPlanner.Reference(volume: volume)
      let toggle = VolumeIntentPlanner.plan(reference, in: candidates, mount: !volume.isMounted)
      let eject = VolumeIntentPlanner.ejectPlan(
        reference, in: disks, unverifiedDiskIDs: unverifiedDiskIDs)
      return WidgetItem(
        kind: .volume, target: reference.identifier, name: volume.name,
        isMounted: volume.isMounted,
        usedFraction: volume.isMounted ? volume.usagePercentage : nil,
        freeText: volume.isMounted ? volume.freeSpace : nil,
        isAlmostFull: LowSpaceRules.warning(for: volume, on: disk.type, threshold: threshold)
          != nil,
        canToggle: toggle == .run(volume), canEject: eject == .run(disk))
    }
  }

  /// Saved shares in their saved order, then shares connected in Finder. A
  /// saved share is addressed by its ID; a Finder share by its mount point,
  /// because its ID is made up again at every launch.
  static func shareItems(_ state: ShareState, threshold: Double?) -> [WidgetItem] {
    let savedIDs = Set(state.saved.map(\.id))
    let manual = state.manual.filter { !savedIDs.contains($0.id) }
    return (state.saved + manual).map { share in
      let isMounted = state.mountedIDs.contains(share.id) || !savedIDs.contains(share.id)
      let usage = isMounted ? state.usage[share.id].flatMap { $0.totalBytes > 0 ? $0 : nil } : nil
      let isReadOnly = share.readOnly || state.readOnlyIDs.contains(share.id)
      let target =
        savedIDs.contains(share.id)
        ? share.id.uuidString : state.mountPoints[share.id] ?? share.id.uuidString
      return WidgetItem(
        kind: .share, target: target, name: share.name, isMounted: isMounted,
        usedFraction: usage?.percentage,
        freeText: usage.map { ShareUsage.formatted($0.freeBytes) },
        isAlmostFull: usage.flatMap {
          LowSpaceRules.warning(for: $0, isReadOnly: isReadOnly, threshold: threshold)
        } != nil,
        canToggle: true, canEject: false)
    }
  }
}
