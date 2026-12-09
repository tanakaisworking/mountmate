//  Created by homielab.com

import XCTest

@testable import MountMate

final class WidgetSnapshotRulesTests: XCTestCase {
  private func volume(
    _ uuid: String, name: String, used: Double? = 0.5, mounted: Bool = true,
    protected: Bool = false, category: DriveCategory = .user
  ) -> Volume {
    Volume(
      id: uuid, deviceIdentifier: "disk9s\(name)", diskUUID: "DISK", name: name,
      isMounted: mounted, mountPoint: mounted ? "/Volumes/\(name)" : nil,
      freeSpace: "12 GB", totalSize: "100 GB", usedSpace: "88 GB", usedBytes: nil,
      fileSystemType: "apfs", usagePercentage: used, category: category,
      isProtected: protected, snapshots: [])
  }

  private func disk(
    _ id: String, _ volumes: [Volume], type: PhysicalDiskType = .physical
  ) -> PhysicalDisk {
    PhysicalDisk(
      id: id, diskUUID: nil, connectionType: "USB", name: "Disk \(id)", totalSize: nil,
      freeSpace: nil, usedSpace: nil, usagePercentage: nil, type: type, isRAIDSet: false,
      partitions: volumes, containers: [], storageError: nil)
  }

  private let uuidA = "11111111-1111-1111-1111-111111111111"
  private let uuidB = "22222222-2222-2222-2222-222222222222"
  private let uuidC = "33333333-3333-3333-3333-333333333333"

  private func volumeItems(
    _ disks: [PhysicalDisk], pinned: [String] = [], unverified: Set<String> = []
  ) -> [WidgetItem] {
    WidgetSnapshotRules.volumeItems(
      disks: disks, unverifiedDiskIDs: unverified, pinnedIDs: pinned, threshold: 0.9)
  }

  func testListsUserVolumesOfExternalDisksOnly() {
    let items = volumeItems([
      disk("disk2", [volume(uuidA, name: "Internal")], type: .internalDisk),
      disk(
        "disk4",
        [volume(uuidB, name: "Backup"), volume(uuidC, name: "EFI", category: .system)]),
    ])
    XCTAssertEqual(items.map(\.name), ["Backup"])
    XCTAssertEqual(items.first?.target, "volume-uuid:\(uuidB):Backup")
  }

  func testPinnedVolumesComeFirstInPinOrder() {
    let items = volumeItems(
      [
        disk("disk4", [volume(uuidA, name: "A"), volume(uuidB, name: "B")]),
        disk("disk5", [volume(uuidC, name: "C")]),
      ],
      pinned: ["DISK-\(uuidC)", "DISK-\(uuidB)"])
    XCTAssertEqual(items.map(\.name), ["C", "B", "A"])
  }

  func testAlmostFullFollowsTheLowSpaceThreshold() {
    let items = volumeItems([
      disk("disk4", [volume(uuidA, name: "Full", used: 0.95), volume(uuidB, name: "Half")])
    ])
    XCTAssertEqual(items.map(\.isAlmostFull), [true, false])
    XCTAssertEqual(items.first?.usedFraction, 0.95)
    XCTAssertEqual(items.first?.freeText, "12 GB")
  }

  func testUnmountedVolumeShowsNoUsageAndCanBeMounted() throws {
    let item = try XCTUnwrap(
      volumeItems([disk("disk4", [volume(uuidA, name: "Off", used: 0.95, mounted: false)])]).first)
    XCTAssertNil(item.usedFraction)
    XCTAssertNil(item.freeText)
    XCTAssertFalse(item.isAlmostFull)
    XCTAssertTrue(item.canToggle)
    XCTAssertTrue(item.canEject)
  }

  /// A protected volume cannot be unmounted, and its disk cannot be ejected.
  func testProtectedVolumeGetsNoUnmountOrEject() {
    let items = volumeItems([
      disk("disk4", [volume(uuidA, name: "Keep", protected: true), volume(uuidB, name: "Other")])
    ])
    XCTAssertEqual(items.map(\.canToggle), [false, true])
    XCTAssertEqual(items.map(\.canEject), [false, false])
  }

  func testDiskImagesComeAfterExternalDisksAndUnverifiedDisksAreLeftOut() {
    let items = volumeItems(
      [
        disk("disk6", [volume(uuidA, name: "Image")], type: .diskImage),
        disk("disk4", [volume(uuidB, name: "Drive")]),
        disk("disk5", [volume(uuidC, name: "Unknown")]),
      ], unverified: ["disk5"])
    XCTAssertEqual(items.map(\.name), ["Drive", "Image"])
  }

  /// Two cards both named "NO NAME" without a volume UUID share one ID.
  func testSameNamedVolumesWithoutUUIDAreListedOnce() {
    let snapshot = WidgetSnapshotRules.snapshot(
      disks: [
        disk("disk4", [volume("disk4s1", name: "NO NAME")]),
        disk("disk5", [volume("disk5s1", name: "NO NAME")]),
      ],
      unverifiedDiskIDs: [], pinnedIDs: [],
      shares: WidgetSnapshotRules.ShareState(
        saved: [], manual: [], mountedIDs: [], usage: [:], readOnlyIDs: [], mountPoints: [:]),
      threshold: 0.9)
    XCTAssertEqual(snapshot.items.map(\.name), ["NO NAME"])
    XCTAssertEqual(snapshot.items.first?.canToggle, false)
  }

  func testSharesShowUsageOnlyWhenMountedAndFinderSharesFollow() {
    let nas = NetworkShare(name: "NAS", server: "nas.local", sharePath: "data", username: "me")
    let backup = NetworkShare(
      name: "Backup", server: "nas.local", sharePath: "backup", username: "me")
    let finder = NetworkShare(name: "Finder", server: "pc.local", sharePath: "x", username: "")
    let items = WidgetSnapshotRules.shareItems(
      WidgetSnapshotRules.ShareState(
        saved: [nas, backup], manual: [finder], mountedIDs: [nas.id],
        usage: [
          nas.id: ShareUsage(totalBytes: 100_000_000_000, freeBytes: 5_000_000_000),
          backup.id: ShareUsage(totalBytes: 100, freeBytes: 1),
        ],
        readOnlyIDs: [], mountPoints: [nas.id: "/Volumes/data", finder.id: "/Volumes/x"]),
      threshold: 0.9)
    XCTAssertEqual(items.map(\.name), ["NAS", "Backup", "Finder"])
    XCTAssertEqual(items.map(\.isMounted), [true, false, true])
    XCTAssertEqual(items[0].usedFraction ?? 0, 0.95, accuracy: 0.001)
    XCTAssertTrue(items[0].isAlmostFull)
    XCTAssertNil(items[1].usedFraction)
    XCTAssertEqual(items.map(\.canEject), [false, false, false])
    // A Finder share's ID changes at every launch: its button names the mount point.
    XCTAssertEqual(items.map(\.target), [nas.id.uuidString, backup.id.uuidString, "/Volumes/x"])
  }

  func testReadOnlyShareIsNeverAlmostFull() {
    let share = NetworkShare(name: "RO", server: "nas.local", sharePath: "ro", username: "me")
    let items = WidgetSnapshotRules.shareItems(
      WidgetSnapshotRules.ShareState(
        saved: [share], manual: [], mountedIDs: [share.id],
        usage: [share.id: ShareUsage(totalBytes: 100, freeBytes: 1)], readOnlyIDs: [share.id],
        mountPoints: [:]),
      threshold: 0.9)
    XCTAssertEqual(items.map(\.isAlmostFull), [false])
  }

  // MARK: - Widget settings

  func testVolumeRowCarriesWhatTheSettingsCanShow() throws {
    var full = volume(uuidA, name: "Backup", used: 0.75)
    full.totalBytes = 400_000_000_000
    let item = try XCTUnwrap(
      volumeItems([disk("disk4", [full])], pinned: ["DISK-\(uuidA)"]).first)
    XCTAssertEqual(item.resolvedSource, .external)
    XCTAssertEqual(item.totalText, "100 GB")
    XCTAssertEqual(item.freeBytes, 100_000_000_000)
    XCTAssertEqual(item.typeText, "apfs")
    XCTAssertEqual(item.pinRank, 0)
    XCTAssertEqual(item.canWarn, true)
  }

  func testFileSystemNameOfAMountedVolumeIsTheKernelsOne() {
    var drive = volume(uuidA, name: "Yotta")
    XCTAssertEqual(WidgetSnapshotRules.fileSystemName(of: drive), "apfs")
    drive.mountedFileSystemType = "exfat"
    XCTAssertEqual(WidgetSnapshotRules.fileSystemName(of: drive), "ExFAT")
    drive.mountedFileSystemType = "ufsd_NTFS"
    XCTAssertEqual(WidgetSnapshotRules.fileSystemName(of: drive), "ufsd_NTFS")
  }

  /// Every protocol, a share that reports no size (webdavfs often says 0),
  /// and names the widget must show as they are.
  func testShareRowsOfEveryProtocol() {
    let shares = [
      NetworkShare(
        name: "Public", server: "nas.local", sharePath: "public", username: "me",
        shareProtocol: .smb),
      NetworkShare(
        name: "Public", server: "mini.local", sharePath: "public", username: "me",
        shareProtocol: .smb),
      NetworkShare(
        name: "export", server: "10.0.0.2", sharePath: "/export", username: "",
        shareProtocol: .nfs),
      NetworkShare(
        name: "共有フォルダ", server: "old.local", sharePath: "share", username: "me",
        shareProtocol: .afp),
      NetworkShare(
        name: "A very long WebDAV share name that does not fit in a widget row",
        server: "dav.example.com", sharePath: "remote.php/dav", username: "me",
        shareProtocol: .webdav),
    ]
    let usage = ShareUsage(totalBytes: 1_000_000_000_000, freeBytes: 250_000_000_000)
    let items = WidgetSnapshotRules.shareItems(
      WidgetSnapshotRules.ShareState(
        saved: shares, manual: [], mountedIDs: Set(shares.map(\.id)),
        usage: [
          shares[0].id: usage, shares[1].id: usage, shares[2].id: usage, shares[3].id: usage,
          shares[4].id: ShareUsage(totalBytes: 0, freeBytes: 0),
        ],
        readOnlyIDs: [], mountPoints: [:]),
      threshold: 0.9)
    XCTAssertEqual(items.map(\.typeText), ["SMB", "SMB", "NFS", "AFP", "WebDAV"])
    XCTAssertEqual(
      items.map(\.serverText),
      ["nas.local", "mini.local", "10.0.0.2", "old.local", "dav.example.com"])
    XCTAssertEqual(Set(items.map(\.id)).count, 5)
    XCTAssertEqual(items.map(\.name), shares.map(\.name))
    XCTAssertEqual(items[0].freeBytes, 250_000_000_000)
    XCTAssertEqual(items[0].usedFraction ?? 0, 0.75, accuracy: 0.001)
    XCTAssertEqual(items[0].totalText, ShareUsage.formatted(1_000_000_000_000))
    // No size: mounted, without usage, free space or a warning.
    XCTAssertTrue(items[4].isMounted)
    XCTAssertNil(items[4].usedFraction)
    XCTAssertNil(items[4].freeText)
    XCTAssertNil(items[4].freeBytes)
    XCTAssertEqual(items[4].canWarn, false)
    XCTAssertEqual(WidgetDisplayRules.repeatedNames(in: items), ["Public"])
  }

  func testStartupDiskComesFirstWithoutButtons() throws {
    let snapshot = WidgetSnapshotRules.snapshot(
      disks: [disk("disk4", [volume(uuidA, name: "Backup")])],
      unverifiedDiskIDs: [], pinnedIDs: [],
      shares: WidgetSnapshotRules.ShareState(
        saved: [], manual: [], mountedIDs: [], usage: [:], readOnlyIDs: [], mountPoints: [:]),
      threshold: 0.8,
      startupDisk: WidgetSnapshotRules.StartupDisk(
        name: "Macintosh HD", fileSystem: "APFS",
        usage: ShareUsage(totalBytes: 500_000_000_000, freeBytes: 60_000_000_000)))
    XCTAssertEqual(snapshot.items.map(\.name), ["Macintosh HD", "Backup"])
    let startup = try XCTUnwrap(snapshot.items.first)
    XCTAssertEqual(startup.resolvedSource, .startupDisk)
    XCTAssertTrue(startup.isAlmostFull)
    XCTAssertFalse(startup.canToggle)
    XCTAssertFalse(startup.canEject)
    XCTAssertEqual(startup.typeText, "APFS")
    for action in [WidgetRequest.Action.mount, .unmount, .eject] {
      XCTAssertFalse(
        WidgetSnapshotRules.allows(
          WidgetRequest(
            kind: .volume, target: WidgetSnapshotRules.startupDiskTarget, action: action,
            createdAt: Date()),
          in: snapshot))
    }
  }

  /// The App Group in the code must be the one both entitlements files ask
  /// for, with the team the project signs with; else the app and the widget
  /// get no shared container and the widget stays empty.
  func testAppGroupMatchesTheEntitlementsAndTheSigningTeam() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent()
    let parts = WidgetStore.appGroupID.split(separator: ".", maxSplits: 1).map(String.init)
    let team = try XCTUnwrap(parts.first)
    let group = try XCTUnwrap(parts.last)
    for path in [
      "MountMate/MountMate.entitlements", "MountMateWidget/MountMateWidget.entitlements",
    ] {
      let entitlements = try XCTUnwrap(
        NSDictionary(contentsOf: root.appendingPathComponent(path)) as? [String: Any])
      XCTAssertEqual(
        entitlements["com.apple.security.application-groups"] as? [String],
        ["$(TeamIdentifierPrefix)\(group)"], path)
    }
    let project = try String(
      contentsOf: root.appendingPathComponent("MountMate.xcodeproj/project.pbxproj"),
      encoding: .utf8)
    let teams = Set(
      Self.matches(of: #"DEVELOPMENT_TEAM = (\w+);"#, in: project))
    XCTAssertEqual(teams, [team])
  }

  private static func matches(of pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
      Range($0.range(at: 1), in: text).map { String(text[$0]) }
    }
  }

  // MARK: - Cloud storage and servers on the network

  func testCloudFolderIsNamedAfterItsAppAndKeepsTheAccount() {
    func split(_ folder: String) -> [String?] {
      let result = WidgetSnapshotRules.cloudNameAndAccount(folderName: folder)
      return [result.name, result.account]
    }
    XCTAssertEqual(split("GoogleDrive-name@example.com"), ["Google Drive", "name@example.com"])
    XCTAssertEqual(split("OneDrive-Personal"), ["OneDrive", "Personal"])
    XCTAssertEqual(split("Box-Team-Folder"), ["Box", "Team-Folder"])
    XCTAssertEqual(split("Dropbox"), ["Dropbox", nil])
  }

  /// A File Provider folder reports no size of its own: no ring, no free
  /// space, no warning, no button. A folder that is its own mount point
  /// shows the size its file system reports.
  func testCloudRowsShowUsageOnlyWhenTheFolderReportsIt() throws {
    let snapshot = WidgetSnapshotRules.snapshot(
      disks: [], unverifiedDiskIDs: [], pinnedIDs: [],
      shares: WidgetSnapshotRules.ShareState(
        saved: [], manual: [], mountedIDs: [], usage: [:], readOnlyIDs: [], mountPoints: [:]),
      threshold: 0.9,
      cloudFolders: [
        .init(folderName: "GoogleDrive-a@example.com", path: "/cloud/a", usage: nil),
        .init(
          folderName: "Mounted-b", path: "/cloud/b",
          usage: ShareUsage(totalBytes: 100_000_000_000, freeBytes: 4_000_000_000)),
        .init(
          folderName: "Zero", path: "/cloud/c", usage: ShareUsage(totalBytes: 0, freeBytes: 0)),
      ])
    XCTAssertEqual(snapshot.items.map(\.name), ["Google Drive", "Mounted", "Zero"])
    XCTAssertEqual(
      snapshot.items.map(\.id), ["cloud:/cloud/a", "cloud:/cloud/b", "cloud:/cloud/c"])
    XCTAssertEqual(Set(snapshot.items.map(\.resolvedSource)), [.cloud])
    XCTAssertEqual(snapshot.items.map(\.isMounted), [true, true, true])
    XCTAssertEqual(snapshot.items.map(\.serverText), ["a@example.com", "b", nil])
    XCTAssertNil(snapshot.items[0].usedFraction)
    XCTAssertNil(snapshot.items[0].freeText)
    XCTAssertEqual(snapshot.items[0].canWarn, false)
    XCTAssertEqual(snapshot.items[1].usedFraction ?? 0, 0.96, accuracy: 0.001)
    XCTAssertEqual(snapshot.items[1].freeText, ShareUsage.formatted(4_000_000_000))
    XCTAssertTrue(snapshot.items[1].isAlmostFull)
    XCTAssertNil(snapshot.items[2].usedFraction)
    for item in snapshot.items {
      XCTAssertFalse(item.canToggle)
      XCTAssertFalse(item.canEject)
      for action in [WidgetRequest.Action.mount, .unmount, .eject] {
        XCTAssertFalse(
          WidgetSnapshotRules.allows(
            WidgetRequest(kind: .cloud, target: item.target, action: action, createdAt: Date()),
            in: snapshot))
      }
    }
  }

  private func service(
    _ name: String, host: String, _ shareProtocol: ShareProtocol, port: Int? = nil
  ) -> BrowsedShareService {
    BrowsedShareService(host: host, port: port, shareProtocol: shareProtocol, displayName: name)
  }

  /// One row per server (SMB first, then NFS, then AFP), sorted by name,
  /// without this Mac and servers that already have a share row.
  func testServerRowsListEachUnknownServerOnce() {
    let saved = NetworkShare(
      name: "Data", server: "Saved-Server.local.", sharePath: "data", username: "me")
    let finder = NetworkShare(name: "X", server: "finder-pc:445", sharePath: "x", username: "")
    let items = WidgetSnapshotRules.serverItems(
      [
        service("Storage", host: "storage.local", .afp),
        service("Storage", host: "storage.local", .smb),
        service("Archive", host: "archive.local", .nfs),
        service("Archive", host: "archive.local", .afp),
        // Resolved to another host name than its NFS service so far.
        service("Archive", host: "archive-1234.local", .afp),
        service("Old Box", host: "old-box.local", .afp),
        service("Saved", host: "saved-server.local", .smb),
        service("Finder PC", host: "finder-pc.local", .smb),
        service("This Mac", host: "this-mac.local", .smb),
        service("Other", host: "other.local", .smb, port: 1445),
      ],
      shares: WidgetSnapshotRules.ShareState(
        saved: [saved], manual: [finder], mountedIDs: [], usage: [:], readOnlyIDs: [],
        mountPoints: [:]),
      localHosts: ["This-Mac"])
    XCTAssertEqual(items.map(\.name), ["Archive", "Old Box", "Other", "Storage"])
    XCTAssertEqual(items.map(\.typeText), ["NFS", "AFP", "SMB", "SMB"])
    XCTAssertEqual(
      items.map(\.serverText),
      ["archive.local", "old-box.local", "other.local:1445", "storage.local"])
    XCTAssertEqual(items.map(\.target), ["nfs/Archive", "afp/Old Box", "smb/Other", "smb/Storage"])
    XCTAssertEqual(Set(items.map(\.resolvedSource)), [.nearbyServer])
    XCTAssertEqual(Set(items.map(\.isMounted)), [false])
    // Mount opens the server in Finder, which only lists SMB shares.
    XCTAssertEqual(items.map(\.canToggle), [false, false, true, true])
    XCTAssertEqual(Set(items.map(\.canEject)), [false])

    let snapshot = WidgetSnapshot(items: items)
    func request(_ action: WidgetRequest.Action, _ target: String = "smb/Storage")
      -> WidgetRequest
    {
      WidgetRequest(kind: .server, target: target, action: action, createdAt: Date())
    }
    XCTAssertTrue(WidgetSnapshotRules.allows(request(.mount), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.unmount), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.eject), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.mount, "nfs/Archive"), in: snapshot))
  }

  /// The row stays the same row while the host it resolves to is filled in.
  func testServerTargetIgnoresTheResolvedHost() {
    XCTAssertEqual(
      WidgetSnapshotRules.serverTarget(service("Office NAS", host: "office-nas.local", .smb)),
      WidgetSnapshotRules.serverTarget(service("Office NAS", host: "nas-1234.local", .smb)))
  }

  /// Built from the row the widget showed, so a press that launched the app
  /// works before browsing found the server again.
  func testServerOpensInFinderByTheAddressOfItsRow() {
    func url(_ services: [BrowsedShareService]) -> [String?] {
      WidgetSnapshotRules.serverItems(
        services,
        shares: WidgetSnapshotRules.ShareState(
          saved: [], manual: [], mountedIDs: [], usage: [:], readOnlyIDs: [], mountPoints: [:]),
        localHosts: []
      ).map { WidgetSnapshotRules.connectURL(forServer: $0)?.absoluteString }
    }
    XCTAssertEqual(
      url([
        service("A", host: "office-nas.local", .smb),
        service("B", host: "nas.local", .smb, port: 1445),
      ]), ["smb://office-nas.local/", "smb://nas.local:1445/"])
    func row(target: String, address: String?, kind: WidgetItem.Kind = .server) -> WidgetItem {
      WidgetItem(
        kind: kind, target: target, name: "X", isMounted: false, usedFraction: nil,
        freeText: nil, isAlmostFull: false, canToggle: true, canEject: false,
        serverText: address)
    }
    // Not a server row, unknown protocol, no address, or more than a host and port.
    for item in [
      row(target: "smb/X", address: "nas.local", kind: .share),
      row(target: "ftp/X", address: "nas.local"),
      row(target: "smb/X", address: nil),
      row(target: "smb/X", address: ""),
      row(target: "smb/X", address: "me@nas.local"),
      row(target: "smb/X", address: "nas.local/share"),
    ] {
      XCTAssertNil(WidgetSnapshotRules.connectURL(forServer: item), item.serverText ?? "nil")
    }
  }

  func testCloudAndServerRowsComeAfterTheShares() {
    let share = NetworkShare(name: "Share", server: "nas.local", sharePath: "s", username: "me")
    let snapshot = WidgetSnapshotRules.snapshot(
      disks: [disk("disk4", [volume(uuidA, name: "Backup")])], unverifiedDiskIDs: [],
      pinnedIDs: [],
      shares: WidgetSnapshotRules.ShareState(
        saved: [share], manual: [], mountedIDs: [], usage: [:], readOnlyIDs: [],
        mountPoints: [:]),
      threshold: 0.9,
      cloudFolders: [.init(folderName: "Dropbox", path: "/cloud/Dropbox", usage: nil)],
      servers: [service("Server", host: "server.local", .smb)])
    XCTAssertEqual(snapshot.items.map(\.name), ["Backup", "Share", "Dropbox", "Server"])
  }

  // MARK: - Requests

  func testOnlyButtonsTheWidgetShowedAreRun() {
    let mounted = WidgetItem(
      kind: .volume, target: "A", name: "A", isMounted: true, usedFraction: 0.5, freeText: "1 GB",
      isAlmostFull: false, canToggle: true, canEject: false)
    let share = WidgetItem(
      kind: .share, target: "B", name: "B", isMounted: false, usedFraction: nil, freeText: nil,
      isAlmostFull: false, canToggle: true, canEject: false)
    let snapshot = WidgetSnapshot(items: [mounted, share])
    func request(_ kind: WidgetItem.Kind, _ target: String, _ action: WidgetRequest.Action)
      -> WidgetRequest
    {
      WidgetRequest(kind: kind, target: target, action: action, createdAt: Date())
    }
    XCTAssertTrue(WidgetSnapshotRules.allows(request(.volume, "A", .unmount), in: snapshot))
    XCTAssertTrue(WidgetSnapshotRules.allows(request(.share, "B", .mount), in: snapshot))
    // No Eject button on that row, already mounted, unknown item, wrong kind.
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.volume, "A", .eject), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.volume, "A", .mount), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.volume, "Z", .unmount), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.share, "A", .unmount), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.share, "B", .eject), in: snapshot))
    XCTAssertFalse(WidgetSnapshotRules.allows(request(.share, "B", .mount), in: nil))
  }

  private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("WidgetRequests-\(UUID().uuidString)")
    addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    return folder
  }

  func testRequestsAreTakenOnceOldestFirst() throws {
    let folder = try temporaryFolder()
    let now = Date()
    let first = WidgetRequest(
      kind: .volume, target: "A", action: .unmount, createdAt: now.addingTimeInterval(-5))
    let second = WidgetRequest(kind: .share, target: "B", action: .mount, createdAt: now)
    try WidgetStore.write(second, to: folder)
    try WidgetStore.write(first, to: folder)
    XCTAssertEqual(WidgetStore.takeRequests(from: folder, now: now), [first, second])
    XCTAssertEqual(WidgetStore.takeRequests(from: folder, now: now), [])
  }

  func testStaleRequestsAreDropped() throws {
    let folder = try temporaryFolder()
    let now = Date()
    try WidgetStore.write(
      WidgetRequest(
        kind: .volume, target: "A", action: .eject,
        createdAt: now.addingTimeInterval(-WidgetRequest.lifetime - 1)), to: folder)
    try "not json".write(
      to: folder.appendingPathComponent("broken.json"), atomically: true, encoding: .utf8)
    XCTAssertEqual(WidgetStore.takeRequests(from: folder, now: now), [])
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
  }

  func testSnapshotRoundTripsThroughJSON() throws {
    let folder = try temporaryFolder()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let snapshot = WidgetSnapshot(items: volumeItems([disk("disk4", [volume(uuidA, name: "A")])]))
    let url = folder.appendingPathComponent("snapshot.json")
    try JSONEncoder().encode(snapshot).write(to: url)
    XCTAssertEqual(WidgetStore.readSnapshot(from: url), snapshot)
    XCTAssertNil(WidgetStore.readSnapshot(from: folder.appendingPathComponent("missing.json")))
  }
}
