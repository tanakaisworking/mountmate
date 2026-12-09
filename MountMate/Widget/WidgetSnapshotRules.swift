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

  /// The startup disk (`/`), read by the app with statfs. Listed for its
  /// free space only: it has no buttons.
  struct StartupDisk: Equatable {
    var name: String
    /// "APFS".
    var fileSystem: String?
    var usage: ShareUsage
  }

  /// The startup disk's `WidgetItem.target`. A volume reference is a
  /// "volume-uuid:" identifier or a volume name, and a volume name cannot
  /// contain ":", so no volume gets the same ID.
  static let startupDiskTarget = "mountmate:startup-disk"

  /// A folder in ~/Library/CloudStorage, where macOS puts the folders of
  /// cloud storage apps (Google Drive, OneDrive, Dropbox…).
  struct CloudFolder: Equatable {
    /// "GoogleDrive-name@example.com", "Dropbox".
    var folderName: String
    var path: String
    /// Only when the folder is a mount point of its own, whose file system
    /// reports the account's storage. A File Provider folder (Google Drive
    /// for desktop) is a folder of the startup disk, whose space says
    /// nothing about the account, and macOS offers no way to read the quota
    /// of another app's provider: nil, and the row shows no ring.
    var usage: ShareUsage?
  }

  static func snapshot(
    disks: [PhysicalDisk], unverifiedDiskIDs: Set<String>, pinnedIDs: [String],
    shares: ShareState, threshold: Double?, startupDisk: StartupDisk? = nil,
    cloudFolders: [CloudFolder] = [], servers: [BrowsedShareService] = [],
    localHosts: Set<String> = []
  ) -> WidgetSnapshot {
    let items =
      (startupDisk.map { [startupDiskItem($0, threshold: threshold)] } ?? [])
      + volumeItems(
        disks: disks, unverifiedDiskIDs: unverifiedDiskIDs, pinnedIDs: pinnedIDs,
        threshold: threshold)
      + shareItems(shares, threshold: threshold)
      + cloudFolders.map { cloudItem($0, threshold: threshold) }
      + serverItems(servers, shares: shares, localHosts: localHosts)
    // Two volumes without a UUID and with the same name get the same ID (and
    // no buttons, see `VolumeIntentPlanner.match`): list the first one only.
    var seen = Set<String>()
    return WidgetSnapshot(items: items.filter { seen.insert($0.id).inserted })
  }

  /// Listed first, as the menu lists internal disks first.
  static func startupDiskItem(_ disk: StartupDisk, threshold: Double?) -> WidgetItem {
    usageItem(
      kind: .volume, target: startupDiskTarget, name: disk.name, usage: disk.usage,
      source: .startupDisk, typeText: disk.fileSystem, threshold: threshold)
  }

  /// A cloud storage folder, named after its app; the account is kept to
  /// tell apart two folders of the same app.
  static func cloudItem(_ folder: CloudFolder, threshold: Double?) -> WidgetItem {
    let (name, account) = cloudNameAndAccount(folderName: folder.folderName)
    return usageItem(
      kind: .cloud, target: folder.path, name: name, usage: folder.usage, source: .cloud,
      serverText: account, threshold: threshold)
  }

  /// The app and the account of a CloudStorage folder, which macOS names
  /// "<App>-<account>" ("GoogleDrive-name@example.com", "OneDrive-Personal")
  /// or "<App>" ("Dropbox").
  static func cloudNameAndAccount(folderName: String) -> (name: String, account: String?) {
    let parts = folderName.split(separator: "-", maxSplits: 1).map(String.init)
    let app = parts.first ?? folderName
    // The folder name runs the words together; the app's own name has a space.
    let appNames = ["GoogleDrive": "Google Drive"]
    return (appNames[app] ?? app, parts.count > 1 ? parts[1] : nil)
  }

  /// A mounted row without buttons whose size is `usage` (none when the
  /// total is unknown or 0).
  private static func usageItem(
    kind: WidgetItem.Kind, target: String, name: String, usage: ShareUsage?,
    source: WidgetItem.Source, typeText: String? = nil, serverText: String? = nil,
    threshold: Double?
  ) -> WidgetItem {
    let usage = usage.flatMap { $0.totalBytes > 0 ? $0 : nil }
    return WidgetItem(
      kind: kind, target: target, name: name, isMounted: true,
      usedFraction: usage?.percentage, freeText: usage.map { ShareUsage.formatted($0.freeBytes) },
      isAlmostFull: usage.flatMap { LowSpaceRules.warning(for: $0, threshold: threshold) } != nil,
      canToggle: false, canEject: false, source: source,
      totalText: usage.map { ShareUsage.formatted($0.totalBytes) }, freeBytes: usage?.freeBytes,
      typeText: typeText, serverText: serverText,
      canWarn: usage.flatMap { LowSpaceRules.warning(for: $0, threshold: 0) } != nil)
  }

  /// Servers found on the network, one row per server, by name: its SMB
  /// service, else NFS, else AFP. Only an SMB row gets a Mount button:
  /// Finder cannot list the exports of an NFS server, and recent macOS has
  /// no AFP client.
  /// Left out: this Mac (`localHosts`), and servers a saved or mounted
  /// share already points at, which have their rows under Network Shares.
  /// A server reached by an IP address in its share is not recognized and
  /// stays listed. A server is one name too: its services resolve one by
  /// one, so the same server can show two host names for a while.
  static func serverItems(
    _ services: [BrowsedShareService], shares: ShareState, localHosts: Set<String>
  ) -> [WidgetItem] {
    var seenHosts = Set(
      (shares.saved + shares.manual).map { MountedNetworkShare.normalizedHost($0.server) }
        + localHosts.map(MountedNetworkShare.normalizedHost))
    let byPreference = [ShareProtocol.smb, .nfs, .afp].flatMap { shareProtocol in
      services.filter { $0.shareProtocol == shareProtocol }
    }
    var seenNames = Set<String>()
    let picked = byPreference.filter {
      let isNewHost = seenHosts.insert(MountedNetworkShare.normalizedHost($0.host)).inserted
      let isNewName = seenNames.insert($0.displayName.lowercased()).inserted
      return isNewHost && isNewName
    }
    return picked.sorted {
      $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
    }
    .map { service in
      WidgetItem(
        kind: .server, target: serverTarget(service), name: service.displayName,
        isMounted: false, usedFraction: nil, freeText: nil, isAlmostFull: false,
        canToggle: service.shareProtocol == .smb, canEject: false, source: .nearbyServer,
        typeText: service.shareProtocol.displayName, serverText: service.serverAddress)
    }
  }

  /// A server row's `WidgetItem.target`: its protocol and announced name
  /// ("smb/Office NAS"), which stay the same while the host name it
  /// resolves to is filled in.
  static func serverTarget(_ service: BrowsedShareService) -> String {
    "\(service.shareProtocol.rawValue)/\(service.displayName)"
  }

  /// The address Finder opens to connect to the server of a server row
  /// ("smb://office-nas.local/"): the protocol its target starts with and
  /// its address. Nil when that is no plain host with an optional port.
  static func connectURL(forServer item: WidgetItem) -> URL? {
    let scheme = item.target.split(separator: "/", maxSplits: 1).first
      .flatMap { ShareProtocol(rawValue: String($0)) }?.urlScheme
    guard item.kind == .server, let scheme, let address = item.serverText,
      let url = URL(string: "\(scheme)://\(address)/"),
      url.host?.isEmpty == false, url.user == nil, url.path == "/", url.query == nil
    else { return nil }
    return url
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
      let used = volume.isMounted ? volume.usagePercentage : nil
      return WidgetItem(
        kind: .volume, target: reference.identifier, name: volume.name,
        isMounted: volume.isMounted,
        usedFraction: used,
        freeText: volume.isMounted ? volume.freeSpace : nil,
        isAlmostFull: LowSpaceRules.warning(for: volume, on: disk.type, threshold: threshold)
          != nil,
        canToggle: toggle == .run(volume), canEject: eject == .run(disk), source: .external,
        totalText: volume.isMounted ? volume.totalSize : nil,
        freeBytes: zip(volume.totalBytes, used).map { Int64(Double($0) * (1 - $1)) },
        typeText: fileSystemName(of: volume),
        pinRank: volume.compositeId.flatMap { pinRank[$0] },
        canWarn: LowSpaceRules.warning(for: volume, on: disk.type, threshold: 0) != nil)
    }
  }

  /// The file system of a mounted volume as Disk Utility names it ("ExFAT"
  /// for the kernel's "exfat"); other kernel names are kept. Unmounted: the
  /// partition type diskutil reports, which can be vague ("Microsoft Basic
  /// Data").
  static func fileSystemName(of volume: Volume) -> String? {
    guard let mounted = volume.mountedFileSystemType else { return volume.fileSystemType }
    let names = [
      "apfs": "APFS", "hfs": "Mac OS Extended", "exfat": "ExFAT", "msdos": "MS-DOS (FAT)",
      "ntfs": "NTFS",
    ]
    return names[mounted.lowercased()] ?? mounted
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
        canToggle: true, canEject: false, source: .network,
        totalText: usage.map { ShareUsage.formatted($0.totalBytes) }, freeBytes: usage?.freeBytes,
        typeText: share.shareProtocol.displayName, serverText: share.server,
        canWarn: usage.flatMap {
          LowSpaceRules.warning(for: $0, isReadOnly: isReadOnly, threshold: 0)
        } != nil)
    }
  }
}

/// Both values, or nil.
private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
  guard let a, let b else { return nil }
  return (a, b)
}
