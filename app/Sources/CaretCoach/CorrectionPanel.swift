import AppKit
import CorrectionEngine

/// The panel that shows what is wrong and why. Non-activating on purpose: it appears while you are
/// typing somewhere else, and it must never take the keystroke that follows.
final class CorrectionPanel: NSPanel {
  private let stack = NSStackView()
  private var onAccept: (() -> Void)?

  /// Called however the panel goes away — accepted, dismissed, or closed with the button — so the
  /// keys it borrowed are always given back.
  var onClose: (() -> Void)?

  init() {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 120),
      styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView],
      backing: .buffered,
      defer: false)

    isFloatingPanel = true
    level = .floating
    hidesOnDeactivate = false
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    isMovableByWindowBackground = true

    // A suggestion that appears next to your caret has nothing to close, minimise or zoom.
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(button)?.isHidden = true
    }
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)

    let content = NSView()
    content.addSubview(stack)
    stack.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    contentView = content
  }

  override var canBecomeKey: Bool { false }

  override func close() {
    super.close()
    onAccept = nil
    onClose?()
  }

  func show(corrections: [Correction], in original: String, accept: @escaping () -> Void) {
    onAccept = accept
    stack.setViews([], in: .top)

    stack.addView(heading("\(corrections.count) to fix"), in: .top)
    for (index, correction) in corrections.enumerated() {
      stack.addView(row(index + 1, correction), in: .top)
    }
    stack.addView(footer(), in: .top)

    _ = original
    positionNearMouse()
    orderFrontRegardless()
  }

  func showMessage(_ message: String) {
    onAccept = nil
    stack.setViews([], in: .top)
    stack.addView(heading(message), in: .top)
    positionNearMouse()
    orderFrontRegardless()
  }

  func acceptFromHotkey() {
    guard let onAccept else { return }
    onAccept()
    close()
  }

  // MARK: - views

  private func heading(_ text: String) -> NSView {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.textColor = .secondaryLabelColor
    return label
  }

  private func row(_ number: Int, _ correction: Correction) -> NSView {
    let change = NSMutableAttributedString()
    change.append(NSAttributedString(
      string: correction.original,
      attributes: [
        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        .foregroundColor: NSColor.secondaryLabelColor,
        .font: NSFont.systemFont(ofSize: 13),
      ]))
    change.append(NSAttributedString(string: "  →  ", attributes: [
      .foregroundColor: NSColor.tertiaryLabelColor, .font: NSFont.systemFont(ofSize: 13),
    ]))
    change.append(NSAttributedString(
      string: correction.replacement,
      attributes: [
        .foregroundColor: NSColor.labelColor,
        .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
      ]))

    let changeLabel = NSTextField(labelWithAttributedString: change)
    let ruleLabel = NSTextField(wrappingLabelWithString: correction.rule)
    ruleLabel.font = .systemFont(ofSize: 11)
    ruleLabel.textColor = .secondaryLabelColor
    ruleLabel.preferredMaxLayoutWidth = 360

    let column = NSStackView(views: [changeLabel, ruleLabel])
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 2

    let marker = NSTextField(labelWithString: "\(number)")
    marker.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    marker.textColor = .systemRed

    let row = NSStackView(views: [marker, column])
    row.orientation = .horizontal
    row.alignment = .firstBaseline
    row.spacing = 8
    return row
  }

  private func footer() -> NSView {
    let label = NSTextField(labelWithString: "⌥⏎ accept    esc dismiss")
    label.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
    label.textColor = .tertiaryLabelColor
    return label
  }

  private func positionNearMouse() {
    layoutIfNeeded()
    let size = stack.fittingSize
    setContentSize(NSSize(width: max(size.width, 380), height: size.height))

    let mouse = NSEvent.mouseLocation
    let origin = NSPoint(x: mouse.x + 12, y: mouse.y - frame.height - 12)
    setFrameOrigin(origin)
  }
}
