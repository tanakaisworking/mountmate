//  Created by homielab.com

import Combine
import Foundation
import WidgetKit

/// Feeds the widget: writes what it shows to the App Group container when
/// the drive or share list changes, and runs the buttons pressed in it (the
/// sandboxed widget extension cannot run diskutil). Main thread only.
final class WidgetBridge {
  static let shared = WidgetBridge()

  private var cancellables = Set<AnyCancellable>()
  private var lastSnapshot: WidgetSnapshot?
  /// Kept when a later read times out, so the row does not blink away.
  private var lastStartupDisk: WidgetSnapshotRules.StartupDisk?

  func start() {
    let drives = DriveManager.shared
    let network = NetworkMountManager.shared
    let persistence = PersistenceManager.shared
    let changes: [AnyPublisher<Void, Never>] = [
      drives.$physicalDisks.map { _ in () }.eraseToAnyPublisher(),
      drives.$unverifiedDiskIDs.map { _ in () }.eraseToAnyPublisher(),
      persistence.$pinnedVolumeIDs.map { _ in () }.eraseToAnyPublisher(),
      persistence.$networkShares.map { _ in () }.eraseToAnyPublisher(),
      network.$mountedShareIDs.map { _ in () }.eraseToAnyPublisher(),
      network.$usageByShareID.map { _ in () }.eraseToAnyPublisher(),
      network.$readOnlyShareIDs.map { _ in () }.eraseToAnyPublisher(),
      network.$manuallyConnectedShares.map { _ in () }.eraseToAnyPublisher(),
      // The low-space threshold and its on/off switch.
      NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
        .map { _ in () }.eraseToAnyPublisher(),
    ]
    // @Published fires before the value changes: read it a moment later,
    // and write once for a burst of changes.
    Publishers.MergeMany(changes)
      .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
      .sink { [weak self] in self?.publish() }
      .store(in: &cancellables)

    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(), nil,
      { _, _, _, _, _ in DispatchQueue.main.async { WidgetBridge.shared.runPendingRequests() } },
      WidgetStore.requestPosted as CFString, nil, .deliverImmediately)
    // Free space shrinks without any mount event (a copy filling a drive),
    // and the menu only reads it again when it opens: read it as often as
    // the low-space check does, while a widget is on the desktop.
    Timer.scheduledTimer(withTimeInterval: LowSpaceRules.pollInterval, repeats: true) { _ in
      WidgetCenter.shared.getCurrentConfigurations { result in
        guard case .success(let widgets) = result, !widgets.isEmpty else { return }
        DispatchQueue.main.async {
          DriveManager.shared.refreshDrives()
          NetworkMountManager.shared.refreshMountStatus(readUsage: true)
        }
      }
    }
    // Presses that launched the app.
    runPendingRequests()
  }

  private func publish() {
    // Not read yet: keep the last snapshot instead of an empty one.
    guard let disks = DriveManager.shared.physicalDisks else { return }
    let network = NetworkMountManager.shared
    let snapshot = WidgetSnapshotRules.snapshot(
      disks: disks,
      unverifiedDiskIDs: DriveManager.shared.unverifiedDiskIDs,
      pinnedIDs: PersistenceManager.shared.pinnedVolumeIDs,
      shares: WidgetSnapshotRules.ShareState(
        saved: PersistenceManager.shared.networkShares, manual: network.manuallyConnectedShares,
        mountedIDs: network.mountedShareIDs, usage: network.usageByShareID,
        readOnlyIDs: network.readOnlyShareIDs, mountPoints: network.mountPointsByShareID),
      threshold: LowSpaceRules.threshold(), startupDisk: readStartupDisk())
    guard snapshot != lastSnapshot else { return }
    guard let url = WidgetStore.snapshotURL else {
      WidgetStore.log.error("No App Group container: check the application-groups entitlement.")
      return
    }
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
      lastSnapshot = snapshot
      WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.widgetKind)
    } catch {
      WidgetStore.log.error(
        "Could not write the widget snapshot: \(error.localizedDescription, privacy: .private)")
    }
  }

  /// Name and free space of the startup disk. Local, so the read returns at
  /// once; the last value read when it fails or shows the same, so a few
  /// bytes written do not reload the widget.
  private func readStartupDisk() -> WidgetSnapshotRules.StartupDisk? {
    guard case .usage(let total, let free) = FileSystemUsage.read(atPath: "/", timeout: 1)
    else { return lastStartupDisk }
    if let last = lastStartupDisk, last.usage.totalBytes == total,
      ShareUsage.formatted(last.usage.freeBytes) == ShareUsage.formatted(free)
    {
      return last
    }
    let root = URL(fileURLWithPath: "/")
    let values = try? root.resourceValues(forKeys: [
      .volumeLocalizedNameKey, .volumeLocalizedFormatDescriptionKey,
    ])
    lastStartupDisk = WidgetSnapshotRules.StartupDisk(
      name: values?.volumeLocalizedName ?? "Macintosh HD",
      fileSystem: values?.volumeLocalizedFormatDescription,
      usage: ShareUsage(totalBytes: total, freeBytes: free))
    return lastStartupDisk
  }

  /// Oldest first, each started after the previous one returned. Unmount
  /// and Eject return once they started (as in the menu), so an Eject pressed
  /// right after an Unmount of the same disk can still find it busy.
  private func runPendingRequests() {
    guard let folder = WidgetStore.requestsURL else { return }
    let shown = WidgetStore.readSnapshot()
    let fresh = WidgetStore.takeRequests(from: folder, now: Date())
    let requests = fresh.filter { WidgetSnapshotRules.allows($0, in: shown) }
    if requests.count < fresh.count {
      WidgetStore.log.info(
        "Dropped \(fresh.count - requests.count, privacy: .public) widget request(s) for buttons the widget did not show"
      )
    }
    guard !requests.isEmpty else { return }
    Task { @MainActor in
      for request in requests {
        await WidgetActionRunner.run(request)
      }
    }
  }
}
