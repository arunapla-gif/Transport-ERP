import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Fill the visible screen frame on launch (below macOS menu bar, above Dock)
    // so users get full-screen space without triggering native full-screen menu bar pop-downs
    if let screen = self.screen ?? NSScreen.main {
      self.setFrame(screen.visibleFrame, display: true)
    } else {
      self.setFrame(NSRect(x: 80, y: 80, width: 1380, height: 860), display: true)
    }

    // Integrate macOS titlebar seamlessly into our dark ERP header
    self.styleMask.insert(.fullSizeContentView)
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.backgroundColor = NSColor(red: 0x1C / 255.0, green: 0x19 / 255.0, blue: 0x17 / 255.0, alpha: 1.0)

    self.minSize = NSSize(width: 1024, height: 680)
    self.title = "Transport ERP"

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
