import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let isLyrics = CommandLine.arguments.contains("--desktop-lyrics")
    if isLyrics {
      flutterViewController.backgroundColor = .clear
      self.styleMask = [.borderless, .resizable]
      self.isOpaque = false
      self.backgroundColor = .clear
      self.hasShadow = false
      self.level = .floating
    }
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: !isLyrics)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
