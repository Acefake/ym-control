import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  var minimizeToTray: Bool = true
  var forceClose: Bool = false

  private var statusItem: NSStatusItem?
  private var trayChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "YM Control"
    self.delegate = self

    RegisterGeneratedPlugins(registry: flutterViewController)
    setupTrayIcon()
    setupTrayChannel(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  private func setupTrayIcon() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let button = item.button {
      if #available(macOS 11.0, *),
         let image = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: "YM Control") {
        image.isTemplate = true
        button.image = image
      } else {
        button.title = "YM"
      }
      button.toolTip = "YM Control"
    }

    let menu = NSMenu()
    let showItem = NSMenuItem(
      title: "显示 YM Control",
      action: #selector(showMainWindow),
      keyEquivalent: ""
    )
    showItem.target = self
    menu.addItem(showItem)
    menu.addItem(NSMenuItem.separator())
    let quitItem = NSMenuItem(
      title: "退出 YM Control",
      action: #selector(quitFromTray),
      keyEquivalent: "q"
    )
    quitItem.target = self
    menu.addItem(quitItem)
    item.menu = menu
    statusItem = item
  }

  private func setupTrayChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.ymcontrol/tray",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "setMinimizeToTray":
        if let enabled = call.arguments as? Bool {
          self.minimizeToTray = enabled
        }
        result(nil)
      case "setTooltip":
        if let tooltip = call.arguments as? String {
          self.statusItem?.button?.toolTip = tooltip
        }
        result(nil)
      case "hideToTray":
        self.orderOut(nil)
        result(nil)
      case "quitApp":
        self.forceClose = true
        NSApp.terminate(nil)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    trayChannel = channel
  }

  @objc private func showMainWindow() {
    NSApp.activate(ignoringOtherApps: true)
    self.makeKeyAndOrderFront(nil)
  }

  @objc private func quitFromTray() {
    guard let channel = trayChannel else {
      forceClose = true
      NSApp.terminate(nil)
      return
    }
    channel.invokeMethod("onQuitRequested", arguments: nil) { [weak self] _ in
      self?.forceClose = true
      NSApp.terminate(nil)
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if minimizeToTray && !forceClose {
      sender.orderOut(nil)
      return false
    }
    return true
  }

  func removeStatusItem() {
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
      statusItem = nil
    }
  }
}
