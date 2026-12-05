import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // Open wide and centered on launch (capped to visible screen frame)
    let targetW: CGFloat = 1380
    let targetH: CGFloat = 860
    if let screen = self.screen ?? NSScreen.main {
      let visible = screen.visibleFrame
      let w = min(targetW, visible.width - 40)
      let h = min(targetH, visible.height - 40)
      let x = visible.origin.x + (visible.width - w) / 2
      let y = visible.origin.y + (visible.height - h) / 2
      self.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
    } else {
      self.setFrame(NSRect(x: 80, y: 80, width: targetW, height: targetH), display: true)
    }

    self.minSize = NSSize(width: 1024, height: 680)
    self.title = "Transport ERP"

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
