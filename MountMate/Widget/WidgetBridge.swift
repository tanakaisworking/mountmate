//  Created by homielab.com

import AppKit
import Combine
import Foundation
import SystemConfiguration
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
  /// Browses for servers only while a placed widget lists them, so a Mac
  /// without such a widget never browses or asks for local network access.
  private var serverBrowser: NetworkShareBrowser?
  private var serverBrowserChanges = Set<AnyCancellable>()
  private var cloudStorageWatcher: DispatchSourceFileSystemObject?
  /// Read off the main thread (`refreshCloudFolders`).
  private var cloudFolders: [WidgetSnapshotRules.CloudFolder] = []
  /// Servers found or gone, a cloud folder added or removed.
  private let otherChanges = PassthroughSubject<Void, Never>()

  /// Where macOS puts the folders of cloud storage apps (File Provider).
  private static let cloudStorageURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/CloudStorage", isDirectory: true)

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
      otherChanges.eraseToAnyPublisher(),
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
    // A widget drawn after its settings changed may list servers now, or no more.
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(), nil,
      { _, _, _, _, _ in DispatchQueue.main.async { WidgetBridge.shared.updateServerBrowsing() } },
      WidgetStore.widgetDrawn as CFString, nil, .deliverImmediately)
    // Free space shrinks without any mount event (a copy filling a drive),
    // and the menu only reads it again when it opens: read it as often as
    // the low-space check does, while a widget is on the desktop.
    Timer.scheduledTimer(withTimeInterval: LowSpaceRules.pollInterval, repeats: true) {
      [weak self] _ in
      // Also stops browsing once the last widget listing servers is removed.
      self?.updateServerBrowsing()
      if self?.cloudStorageWatcher == nil {
        self?.watchCloudStorage()
      }
      self?.refreshCloudFolders()
      WidgetCenter.shared.getCurrentConfigurations { result in
        guard case .success(let widgets) = result, !widgets.isEmpty else { return }
        DispatchQueue.main.async {
          DriveManager.shared.refreshDrives()
          NetworkMountManager.shared.refreshMountStatus(readUsage: true)
        }
      }
    }
    watchCloudStorage()
    refreshCloudFolders()
    updateServerBrowsing()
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
      threshold: LowSpaceRules.threshold(), startupDisk: readStartupDisk(),
      cloudFolders: cloudFolders, servers: serverBrowser?.services ?? [],
      localHosts: serverBrowser == nil ? [] : localHostNames())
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

  /// Reads the cloud storage folders in the background, and writes the
  /// snapshot again when they changed. Main thread.
  private func refreshCloudFolders() {
    DispatchQueue.global(qos: .utility).async {
      let folders = Self.readCloudFolders()
      DispatchQueue.main.async {
        guard folders != self.cloudFolders else { return }
        self.cloudFolders = folders
        self.otherChanges.send()
      }
    }
  }

  /// The folders in ~/Library/CloudStorage. A folder is asked for its size
  /// only when it is a mount point of its own, with the timeout of every
  /// capacity read.
  private static func readCloudFolders() -> [WidgetSnapshotRules.CloudFolder] {
    let urls: [URL]
    do {
      urls = try FileManager.default.contentsOfDirectory(
        at: cloudStorageURL, includingPropertiesForKeys: [.isDirectoryKey],
        options: .skipsHiddenFiles)
    } catch CocoaError.fileReadNoSuchFile {
      // No cloud storage app yet.
      return []
    } catch {
      WidgetStore.log.error(
        "Could not list the cloud storage folders: \(error.localizedDescription, privacy: .private)"
      )
      return []
    }
    let folders = urls.filter {
      (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
    let mountPoints = Set(MountTable.entries()?.map(\.mountPoint) ?? [])
    return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { url in
      var usage: ShareUsage?
      if mountPoints.contains(url.path),
        case .usage(let total, let free) = FileSystemUsage.read(atPath: url.path, timeout: 1)
      {
        usage = ShareUsage(totalBytes: total, freeBytes: free)
      }
      return WidgetSnapshotRules.CloudFolder(
        folderName: url.lastPathComponent, path: url.path, usage: usage)
    }
  }

  /// Reads the folders again when a cloud storage app adds or removes its
  /// folder. Before the first cloud app there is no folder to watch; the
  /// poll picks up the folder then.
  private func watchCloudStorage() {
    let descriptor = open(Self.cloudStorageURL.path, O_EVTONLY)
    guard descriptor >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: .write, queue: .main)
    source.setEventHandler { [weak self] in self?.refreshCloudFolders() }
    source.setCancelHandler { close(descriptor) }
    source.resume()
    cloudStorageWatcher = source
  }

  /// This Mac's names, so the widget does not offer it as a server: its
  /// local host name, and the host name derived from its computer name,
  /// which a service is known by until it resolves.
  private func localHostNames() -> Set<String> {
    var names = Set<String>()
    if let host = SCDynamicStoreCopyLocalHostName(nil) as String? {
      names.insert(host)
    }
    if let computer = SCDynamicStoreCopyComputerName(nil, nil) as String? {
      names.insert(NetworkServiceResolver.fallbackHost(forServiceName: computer))
    }
    return names
  }

  /// Browses while a placed widget lists servers on the network, and stops
  /// (dropping the server rows) when none does.
  private func updateServerBrowsing() {
    guard #available(macOS 14.0, *) else { return }
    // The unit tests run inside the app: browsing there would ask for local
    // network access in the middle of a test run.
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
    WidgetCenter.shared.getCurrentConfigurations { result in
      guard case .success(let widgets) = result else { return }
      let wanted = widgets.contains {
        $0.kind == WidgetStore.widgetKind
          && $0.widgetConfigurationIntent(of: DrivesWidgetConfiguration.self)?.listsNearbyServers
            == true
      }
      DispatchQueue.main.async { self.setServerBrowsing(wanted) }
    }
  }

  /// A browser that failed (local network access denied) is dropped, so
  /// the next check starts a new one, which works once access is allowed.
  private func setServerBrowsing(_ wanted: Bool) {
    guard wanted != (serverBrowser != nil) else { return }
    serverBrowserChanges.removeAll()
    if wanted {
      let browser = NetworkShareBrowser(types: NetworkServiceResolver.widgetBrowsedTypes)
      browser.$services.sink { [weak self] _ in self?.otherChanges.send() }
        .store(in: &serverBrowserChanges)
      browser.$failed.filter { $0 }
        .sink { [weak self] _ in
          WidgetStore.log.info(
            "Browsing for servers failed (local network access denied?); trying again at the next check"
          )
          DispatchQueue.main.async { self?.setServerBrowsing(false) }
        }
        .store(in: &serverBrowserChanges)
      browser.start()
      serverBrowser = browser
    } else {
      serverBrowser?.stop()
      serverBrowser = nil
      otherChanges.send()
    }
  }

  /// Opens a server row of the snapshot the widget showed in Finder, which
  /// asks for the password when needed and lists its shares; the share
  /// picked then shows under Network Shares. Read from the snapshot, so a
  /// press that launched the app works before browsing found anything. The
  /// error text, or nil when Finder opened it.
  func openServer(target: String) -> String? {
    let item = WidgetStore.readSnapshot()?.items.first {
      $0.kind == .server && $0.target == target
    }
    if let url = item.flatMap(WidgetSnapshotRules.connectURL(forServer:)),
      NSWorkspace.shared.open(url)
    {
      return nil
    }
    WidgetStore.log.error("Could not open a server listed in the widget in Finder")
    return IntentMessages.shareFailure(name: item?.name ?? target, reason: nil)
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
