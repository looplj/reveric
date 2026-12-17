import Cocoa
import FlutterMacOS
import XCTest
@testable import Reveric

class RunnerTests: XCTestCase {

  func testUnhandledEscapeDoesNotReenterKeyEquivalentsAsANewEvent() {
    let window = MainFlutterWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    let view = KeyEquivalentProbeView(frame: window.contentView!.bounds)
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    window.makeFirstResponder(view)

    for _ in 0..<2 {
      let escape = keyEvent(window: window, keyCode: 53, characters: "\u{1b}")
      view.unhandledEvent = escape
      view.events.removeAll()

      // Model Flutter returning an unhandled key to NSWindow asynchronously,
      // when NSApp.currentEvent no longer refers to that key.
      window.keyDown(with: escape)

      XCTAssertEqual(view.events.count, 1)
      XCTAssertTrue(view.events.first === escape)
    }
  }

  func testFirstEscapeAndOtherKeyEquivalentsStillReachContent() {
    let window = MainFlutterWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    let view = KeyEquivalentProbeView(frame: window.contentView!.bounds)
    window.contentView = view
    window.makeFirstResponder(view)

    let escape = keyEvent(window: window, keyCode: 53, characters: "\u{1b}")
    XCTAssertTrue(window.performKeyEquivalent(with: escape))
    XCTAssertTrue(view.events.last === escape)

    let shortcut = keyEvent(window: window, keyCode: 0, characters: "a", modifiers: .command)
    XCTAssertTrue(window.performKeyEquivalent(with: shortcut))
    XCTAssertTrue(view.events.last === shortcut)
    XCTAssertEqual(view.events.count, 2)
  }

  private func keyEvent(
    window: NSWindow, keyCode: UInt16, characters: String,
    modifiers: NSEvent.ModifierFlags = []
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: modifiers,
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil,
      characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: keyCode
    )!
  }

  func testMainViewIsReattachedAfterEnablingMultiView() {
    let flutterViewController = FlutterViewController()

    MainFlutterWindow.prepareEngineForMultiView(flutterViewController)

    XCTAssertTrue(flutterViewController.engine.viewController === flutterViewController)

    // The windowing API calls this selector again when creating its first
    // native window. It must be an idempotent no-op instead of throwing the
    // late-enable NSInternalInconsistencyException.
    let enableMultiView = NSSelectorFromString("enableMultiView")
    XCTAssertTrue(flutterViewController.engine.responds(to: enableMultiView))
    _ = flutterViewController.engine.perform(enableMultiView)
  }

  func testRestoredWindowPositionIsKeptInsideVisibleScreen() {
    let visibleFrame = NSRect(x: 0, y: 24, width: 1440, height: 876)

    let origin = MainFlutterWindow.clampedWindowOrigin(
      NSPoint(x: 2400, y: -500),
      windowSize: NSSize(width: 640, height: 640),
      visibleFrames: [visibleFrame],
      fallbackVisibleFrame: visibleFrame
    )

    XCTAssertEqual(origin.x, 800, accuracy: 0.001)
    XCTAssertEqual(origin.y, 24, accuracy: 0.001)
  }

  func testRestoredWindowPositionPreservesNegativeDisplayCoordinates() {
    let leftDisplay = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
    let primaryDisplay = NSRect(x: 0, y: 0, width: 1440, height: 900)

    let origin = MainFlutterWindow.clampedWindowOrigin(
      NSPoint(x: -1500, y: 120),
      windowSize: NSSize(width: 640, height: 640),
      visibleFrames: [leftDisplay, primaryDisplay],
      fallbackVisibleFrame: primaryDisplay
    )

    XCTAssertEqual(origin.x, -1500, accuracy: 0.001)
    XCTAssertEqual(origin.y, 120, accuracy: 0.001)
  }

  func testTextInputSemanticsWorkaroundInstallsOnPinnedFlutterEngine() {
    XCTAssertTrue(MainFlutterWindow.installTextInputSemanticsWorkaround())
    XCTAssertTrue(MainFlutterWindow.installTextInputSemanticsWorkaround())
  }

  func testTextInputSemanticsWorkaroundGuardsComposingDefersAttachAndClearsClient() {
    var voiceOverEnabled = false
    XCTAssertTrue(
      MainFlutterWindow.installTextInputSemanticsWorkaround(
        textFieldClass: FakeFlutterTextField.self,
        inputPluginClass: FakeFlutterTextInputPlugin.self,
        isVoiceOverEnabled: { voiceOverEnabled }
      )
    )

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    let container = NSView(frame: window.contentView!.bounds)
    window.contentView = container

    let plugin = FakeFlutterTextInputPlugin(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
    let textField = FakeFlutterTextField(fieldEditor: plugin)
    container.addSubview(textField)
    container.addSubview(plugin)
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    window.makeFirstResponder(plugin)

    // 0. VoiceOver disabled: startEditing must never hijack the text input plugin.
    textField.startEditing()
    drainMainQueue()
    XCTAssertEqual(textField.originalStartEditingCount, 0)
    XCTAssertTrue(window.firstResponder === plugin)

    // Enable VoiceOver for the remaining checks.
    voiceOverEnabled = true

    // 1. IME composing active: startEditing must not run synchronously or asynchronously.
    plugin.composing = true
    textField.startEditing()
    XCTAssertEqual(textField.originalStartEditingCount, 0)
    drainMainQueue()
    XCTAssertEqual(textField.originalStartEditingCount, 0)

    // 2. Focus moved away before the deferred turn: startEditing must not steal focus.
    plugin.composing = false
    textField.startEditing()
    XCTAssertEqual(textField.originalStartEditingCount, 0)
    window.makeFirstResponder(container)
    drainMainQueue()
    XCTAssertEqual(textField.originalStartEditingCount, 0)

    // 3. Idle and plugin is firstResponder: startEditing is deferred out of the frame
    //    and coalesced to a single invocation on the next main-queue turn.
    window.makeFirstResponder(plugin)
    textField.startEditing()
    textField.startEditing()
    XCTAssertEqual(textField.originalStartEditingCount, 0)
    drainMainQueue()
    XCTAssertEqual(textField.originalStartEditingCount, 1)

    // 4. Removing the textField while plugin is its field editor rescues firstResponder
    //    onto the parent view instead of stranding firstResponder on NSWindow.
    textField.selectText(textField)
    plugin.client = textField
    XCTAssertTrue(textField.currentEditor() === plugin)
    textField.removeFromSuperview()
    XCTAssertTrue(plugin.superview === container)
    XCTAssertTrue(window.firstResponder === plugin)
    XCTAssertNil(plugin.client)

    // 5. Resigning / clearing client clears the stale weak `client` reference.
    plugin.client = textField
    plugin.resignAndRemoveFromSuperview()
    XCTAssertEqual(plugin.originalResignCount, 1)
    XCTAssertNil(plugin.client)
  }

  private func drainMainQueue() {
    let expectation = expectation(description: "drain main queue")
    DispatchQueue.main.async {
      expectation.fulfill()
    }
    wait(for: [expectation], timeout: 2.0)
  }

}

private final class KeyEquivalentProbeView: NSView {
  var unhandledEvent: NSEvent?
  var events: [NSEvent] = []

  override var acceptsFirstResponder: Bool { true }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    events.append(event)
    return event !== unhandledEvent
  }

}

private final class FakeFlutterTextFieldCell: NSTextFieldCell {
  private weak var editor: NSTextView?

  init(editor: NSTextView) {
    self.editor = editor
    super.init(textCell: "")
    isEditable = true
    isSelectable = true
  }

  required init(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func fieldEditor(for controlView: NSView) -> NSTextView? {
    editor
  }
}

private final class FakeFlutterTextField: NSTextField {
  var originalStartEditingCount = 0

  init(fieldEditor: NSTextView) {
    super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
    self.cell = FakeFlutterTextFieldCell(editor: fieldEditor)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc dynamic func startEditing() {
    originalStartEditingCount += 1
  }
}

private final class FakeFlutterTextInputPlugin: NSTextView {
  var composing = false
  var originalResignCount = 0
  @objc dynamic weak var client: NSTextField?

  override func hasMarkedText() -> Bool {
    composing
  }

  @objc dynamic func resignAndRemoveFromSuperview() {
    originalResignCount += 1
    removeFromSuperview()
  }
}
