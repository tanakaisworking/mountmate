# Widget settings screenshots

Rendered with ImageRenderer from the widget views of the pull request (MountMateWidget/WidgetViews.swift), without placing a widget on the desktop. 2x scale.

- `*.png` at the top: made-up test data in `widget-test-data.json` (SMB, NFS, AFP and WebDAV shares, a WebDAV share that reports no size, a long name, a Japanese name, two shares named "Public" on different servers, a saved share that is not connected, external drives and the startup disk). The file name says the settings.
- `live/`: the snapshot the app wrote on a MacBook (macOS 27.2.1) with local test shares only: five WebDAV shares and one NFS share served by rclone on 127.0.0.1, and three saved shares that are not connected (WebDAV, SMB, AFP). `live-network.json` is that snapshot.
- `render.swift`: the renderer. Build it with the files listed in its first comment.

