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
    // Presses that launched the app.
    runPendingRequests()
  }

  private func publish() {
    let network = NetworkMountManager.shared
    let snapshot = WidgetSnapshotRules.snapshot(
      disks: DriveManager.shared.physicalDisks ?? [],
      unverifiedDiskIDs: DriveManager.shared.unverifiedDiskIDs,
      pinnedIDs: PersistenceManager.shared.pinnedVolumeIDs,
      shares: WidgetSnapshotRules.ShareState(
        saved: PersistenceManager.shared.networkShares, manual: network.manuallyConnectedShares,
        mountedIDs: network.mountedShareIDs, usage: network.usageByShareID,
        readOnlyIDs: network.readOnlyShareIDs),
      threshold: LowSpaceRules.threshold())
    guard snapshot != lastSnapshot, let url = WidgetStore.snapshotURL else { return }
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
      lastSnapshot = snapshot
      WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.widgetKind)
    } catch {
      WidgetStore.log.error(
        "Could not write the widget snapshot: \(error.localizedDescription, privacy: .public)")
    }
  }

  private func runPendingRequests() {
    guard let folder = WidgetStore.requestsURL else { return }
    for request in WidgetStore.takeRequests(from: folder, now: Date()) {
      Task { @MainActor in await WidgetActionRunner.run(request) }
    }
  }
}
