//  Created by homielab.com

import Foundation

/// Runs a widget button in the app, through the same steps as the Shortcuts
/// actions (`IntentActions`). A failure shows the alert the menu shows.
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
        guard let error = await IntentActions.eject(disk: disk) else { return nil }
        return IntentMessages.volumeEjectFailure(name: reference.name, reason: error)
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
        guard let error = await IntentActions.unmount(volume: volume) else { return nil }
        return IntentMessages.shareUnmountFailure(name: volume.name, reason: error)
      }
    case (.share, let action):
      let shares =
        PersistenceManager.shared.networkShares + NetworkMountManager.shared.manuallyConnectedShares
      guard let share = shares.first(where: { $0.id.uuidString == request.target }) else {
        return IntentMessages.shareNotFound()
      }
      if action == .mount {
        guard let error = await IntentActions.mount(share: share) else { return nil }
        return IntentMessages.shareFailure(name: share.name, reason: error)
      }
      guard let error = await IntentActions.unmount(share: share) else { return nil }
      return IntentMessages.shareUnmountFailure(name: share.name, reason: error)
    }
  }
}
