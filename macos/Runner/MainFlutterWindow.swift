import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.contains(.command),
       let chars = event.charactersIgnoringModifiers?.lowercased() {
      switch chars {
      case "q":
        NSApp.terminate(nil)
        return true
      case "w":
        self.performClose(nil)
        return true
      default:
        break
      }
    }
    if super.performKeyEquivalent(with: event) {
      return true
    }
    if let mainMenu = NSApp.mainMenu, mainMenu.performKeyEquivalent(with: event) {
      return true
    }
    return false
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController.init()
    self.contentViewController = flutterViewController

    self.animationBehavior = .none
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask = [.borderless]
    self.level = .popUpMenu
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    self.isOpaque = false
    self.backgroundColor = .clear
    self.hasShadow = true
    self.minSize = NSSize(width: 400, height: 540)
    self.setFrame(NSRect(x: 0, y: 0, width: 400, height: 720), display: false)

    if let contentView = self.contentView {
      contentView.wantsLayer = true
      contentView.layer?.cornerRadius = 14
      contentView.layer?.masksToBounds = true
      contentView.layer?.borderWidth = 0
    }

    self.orderOut(nil)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
