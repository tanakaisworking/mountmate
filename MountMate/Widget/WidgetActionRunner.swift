//  Created by homielab.com

import Foundation

/// Runs a widget button in the app, through the same steps as the Shortcuts
/// actions (`IntentActions`). Unmount and eject go through the menu's
/// Time Machine check. A failure shows the alert the menu shows.
@MainActor
enum WidgetActionRunner {
  static func run(_ request: WidgetRequest) async {
    WidgetStore.log.info(
      "Running widget \(request.action.rawValue, privacy: .public) of a \(request.kind.rawValue, privacy: .public)"
    )
    guard let message = await failure(of: request) else { return }
    let title: String
    switch request.action {
    case .mount: title = NSLocalizedString("Mount Failed", comment: "Alert title")
    case .unmount: title = NSLocalizedString("Unmount Failed", comment: "Alert title")
    case .eject: title = NSLocalizedString("Eject Failed", comment: "Alert title")
    }
    DriveManager.shared.userActionError = AppAlert(title: title, message: message, kind: .basic)
  }

  /// The error text, or nil when the request succeeded or had nothing to do.
  private static func failure(of request: WidgetRequest) async -> String? {
    switch (request.kind, request.action) {
    case (.volume, .eject):
      let reference = VolumeIntentPlanner.Reference(identifier: request.target)
      switch await IntentActions.ejectPlan(reference) {
      case .failure(let message): return message
      case .run(let disk):
        // Reports its own errors, like the menu's Eject.
        DriveManager.shared.ejectAskingAboutTimeMachine(disk)
        return nil
      }
    case (.volume, let action):
      let mount = action == .mount
      switch await IntentActions.volumePlan(.init(identifier: request.target), mount: mount) {
      case .failure(let message): return message
      case .alreadyDone: return nil
      case .run(let volume):
        if mount {
          guard let error = await IntentActions.mount(volume: volume) else { return nil }
          return IntentMessages.shareFailure(name: volume.name, reason: error)
        }
        DriveManager.shared.unmountAskingAboutTimeMachine(volume)
        return nil
      }
    case (.share, .eject):
      // The widget offers no Eject for a share.
      return nil
    case (.share, let action):
      let network = await IntentActions.refreshedNetworkManager()
      // A share connected in Finder gets a new ID at every launch, so it is
      // found by its mount point (see `WidgetSnapshotRules.shareItems`).
      let saved = PersistenceManager.shared.networkShares.first {
        $0.id.uuidString == request.target
      }
      let share =
        saved
        ?? network.manuallyConnectedShares.first {
          network.mountPointsByShareID[$0.id] == request.target
        }
      guard let share else {
        // Unmounting a share that is gone already (ejected in Finder since
        // the widget drew it) has nothing left to do.
        return action == .unmount ? nil : IntentMessages.shareNotFound()
      }
      if saved == nil, action == .unmount {
        return await unmountFinderShare(named: share.name, at: request.target)
      }
      if action == .mount {
        guard let error = await IntentActions.mount(share: share) else { return nil }
        return IntentMessages.shareFailure(name: share.name, reason: error)
      }
      guard let error = await IntentActions.unmount(share: share) else { return nil }
      return IntentMessages.shareUnmountFailure(name: share.name, reason: error)
    case (.server, .mount):
      return WidgetBridge.shared.openServer(target: request.target)
    case (.server, _), (.cloud, _):
      // The widget offers only Mount for a server, and no button for a
      // cloud folder.
      return nil
    }
  }

  /// Unmounts a share connected in Finder where the widget showed it, as the
  /// menu's Unmount for Finder shares does. Its address, made up from the
  /// mount source, need not match the mount table (a WebDAV share at the
  /// server's root gets the folder name as its path), so it is not looked up.
  private static func unmountFinderShare(named name: String, at mountPoint: String) async
    -> String?
  {
    let target = NetworkMountManager.ShareUnmountTarget(name: name, mountPoint: mountPoint)
    let reasons = await Task.detached {
      NetworkMountManager.unmountShares([target], force: false).map(\.failure.message)
    }.value
    NetworkMountManager.shared.refreshMountStatus()
    return reasons.first.map { IntentMessages.shareUnmountFailure(name: name, reason: $0) }
  }
}
