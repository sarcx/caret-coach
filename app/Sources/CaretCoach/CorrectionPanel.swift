import AppKit
import CorrectionEngine

/// The panel that shows what is wrong and why. Non-activating on purpose: it appears while you are
/// typing somewhere else, and it must never take the keystroke that follows.
final class CorrectionPanel: NSPanel {
  private let stack = NSStackView()
  private var onAccept: (() -> Void)?
  private var showsChoices = false

  /// Called with the index of the chosen wording: 0 for the suggestion shown, then its
  /// alternatives in order.
  var onChoose: ((Int) -> Void)?

  /// Called however the panel goes away — accepted, dismissed, or closed with the button — so the
  /// keys it borrowed are always given back.
  var onClose: (() -> Void)?

  /// Called whenever the panel appears, message or suggestion. It has no close button and never
  /// takes focus, so whatever this hands out is the only way to make it go away again.
  var onShow: (() -> Void)?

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

  func show(
    corrections: [Correction], caret: CGRect?, field: CGRect? = nil,
    accept: @escaping () -> Void
  ) {
    onAccept = accept
    showsChoices = corrections.count == 1
    stack.setViews([], in: .top)

    stack.addView(heading(corrections.count == 1 ? "1 to fix" : "\(corrections.count) to fix"), in: .top)
    for (index, correction) in corrections.enumerated() {
      stack.addView(row(index + 1, correction), in: .top)
    }
    stack.addView(footer("⌥⏎ accept    esc dismiss"), in: .top)

    // The caret if the app knows where it is; otherwise the field it is in, which is still beside
    // what you are writing. The mouse pointer is the last resort, and it is a poor one — it may be
    // on another screen entirely.
    if let caret {
      position(underCaret: caret)
    } else if let field {
      position(underCaret: field)
    } else {
      positionNearMouse()
    }
    orderFrontRegardless()
    onShow?()
  }

  func showMessage(_ message: String) {
    onAccept = nil
    // A message replacing a suggestion must not leave ⌥1–⌥5 applying the suggestion that is gone.
    showsChoices = false
    stack.setViews([], in: .top)

    // Wrapping, because these run to several lines: the field report is a small table.
    let label = NSTextField(wrappingLabelWithString: message)
    label.font = message.contains("\n")
      ? .monospacedSystemFont(ofSize: 11, weight: .regular)
      : .systemFont(ofSize: 12, weight: .medium)
    label.textColor = .labelColor
    label.preferredMaxLayoutWidth = 380
    stack.addView(label, in: .top)
    stack.addView(footer("esc dismiss"), in: .top)

    positionNearMouse()
    orderFrontRegardless()
    onShow?()
  }

  func acceptFromHotkey() {
    guard let onAccept else { return }
    onAccept()
    close()
  }

  func chooseFromHotkey(_ index: Int) {
    guard showsChoices, let onChoose else { return }
    onChoose(index)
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

    var views: [NSView] = [changeLabel, ruleLabel]

    // Only offered when there is a single correction on screen: the number keys would otherwise be
    // ambiguous about which of several findings they applied to.
    if showsChoices, !correction.alternatives.isEmpty {
      let choices = correction.alternatives.enumerated()
        .map { "⌥\($0.offset + 2) \($0.element)" }
        .joined(separator: "    ")

      let label = NSTextField(labelWithString: "⌥1 \(correction.replacement)    \(choices)")
      label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
      label.textColor = .labelColor
      views.append(label)
    }

    let column = NSStackView(views: views)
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

  private func footer(_ keys: String) -> NSView {
    let label = NSTextField(labelWithString: keys)
    label.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
    label.textColor = .tertiaryLabelColor
    return label
  }

  /// Places the panel under the caret. The accessibility API measures from the top-left of the
  /// primary display with y increasing downward; windows are placed from the bottom-left with y
  /// increasing upward. Only the left edge of the rectangle is trusted — a field asked for the
  /// bounds of a zero-length caret may answer with the whole line, as Notes does.
  func position(underCaret axRect: CGRect) {
    layoutIfNeeded()
    let size = stack.fittingSize
    setContentSize(NSSize(width: max(size.width, 380), height: size.height))

    // The flip is measured from the display at the origin, found rather than assumed: the
    // accessibility API counts downward from that display's top-left corner, and
    // `NSScreen.screens.first` is not reliably that display.
    guard let atOrigin = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.main
    else {
      positionNearMouse()
      return
    }

    let topInCocoa = atOrigin.frame.maxY - axRect.origin.y
    let bottomInCocoa = topInCocoa - axRect.height
    let anchor = NSPoint(x: axRect.origin.x, y: bottomInCocoa)

    // Whichever display the anchor lands on, with a real fallback: when the point belongs to no
    // display, leaving the window unclamped lets AppKit drop it anywhere on screen.
    let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main ?? atOrigin
    let usable = screen.visibleFrame

    var origin = NSPoint(x: anchor.x, y: bottomInCocoa - frame.height - 8)

    // Below the line normally; above it when there is no room underneath.
    if origin.y < usable.minY {
      origin.y = topInCocoa + 8
    }

    origin.x = min(max(origin.x, usable.minX + 8), usable.maxX - frame.width - 8)
    origin.y = min(max(origin.y, usable.minY + 8), usable.maxY - frame.height - 8)

    setFrameOrigin(origin)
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
