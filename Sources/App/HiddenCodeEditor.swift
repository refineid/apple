// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit

  /// The keyboard editor behind the drawn pairing-code boxes.
  ///
  /// The boxes draw the code. This editor reads keys, paste, and
  /// VoiceOver, and it paints nothing: no text, selection, caret, or
  /// focus ring.
  internal final class HiddenCodeEditor: NSTextView {
    /// Tall enough for one line; the width follows the boxes.
    private static let containerHeight: CGFloat = 32

    override internal var acceptsFirstResponder: Bool { isEditable }

    override internal var focusRingType: NSFocusRingType {
      get { .none }
      set {
        // The boxes show focus. A ring around the editor would cover them.
      }
    }

    /// The last focus request token consumed by this editor.
    internal var handledFocusRequest = 0

    /// Whether this editor has already taken first responder at least once.
    internal var hasFocusedOnce = false

    /// The focus request waiting for this editor to become first responder.
    internal var pendingFocusRequest: CodeBoxEditor.FocusRequest?

    /// Whether the current refusal has already selected the code.
    internal var didSelectRefusal = false

    /// Reports first-responder changes to the SwiftUI field.
    internal var focusChanged: (@MainActor (HiddenCodeEditor) -> Void)?

    override internal init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
      let storage = NSTextStorage()
      let layout = NSLayoutManager()
      storage.addLayoutManager(layout)
      let textContainer =
        container
        ?? NSTextContainer(
          size: NSSize(width: frameRect.width, height: Self.containerHeight))
      textContainer.widthTracksTextView = true
      layout.addTextContainer(textContainer)
      super.init(frame: frameRect, textContainer: textContainer)
      drawsBackground = false
      backgroundColor = .clear
      insertionPointColor = .clear
      textColor = .clear
      isRichText = false
      smartInsertDeleteEnabled = false
      isAutomaticQuoteSubstitutionEnabled = false
      isAutomaticDashSubstitutionEnabled = false
      isAutomaticTextReplacementEnabled = false
      isAutomaticLinkDetectionEnabled = false
      isAutomaticDataDetectionEnabled = false
      isContinuousSpellCheckingEnabled = false
      isAutomaticSpellingCorrectionEnabled = false
      isAutomaticTextCompletionEnabled = false
      inlinePredictionType = .no
      writingToolsBehavior = .none
      focusRingType = .none
      selectedTextAttributes = [
        .foregroundColor: NSColor.clear,
        .backgroundColor: NSColor.clear,
      ]
    }

    @available(*, unavailable)
    internal required init?(coder _: NSCoder) {
      nil
    }

    @objc
    override internal func accessibilityRole() -> NSAccessibility.Role? {
      .textField
    }

    @objc
    internal func accessibilityRoleAttribute() -> NSAccessibility.Role {
      .textField
    }

    override internal func becomeFirstResponder() -> Bool {
      let became = super.becomeFirstResponder()
      if became {
        hasFocusedOnce = true
        pendingFocusRequest = nil
        focusChanged?(self)
      }
      return became
    }

    override internal func resignFirstResponder() -> Bool {
      let resigned = super.resignFirstResponder()
      if resigned {
        pendingFocusRequest = nil
        focusChanged?(self)
      }
      return resigned
    }

    override internal func insertTab(_ sender: Any?) {
      window?.selectNextKeyView(sender)
    }

    override internal func insertTabIgnoringFieldEditor(_ sender: Any?) {
      window?.selectNextKeyView(sender)
    }

    override internal func insertBacktab(_ sender: Any?) {
      window?.selectPreviousKeyView(sender)
    }

    override internal func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let request = pendingFocusRequest, window != nil else { return }
      // Taking focus here would write SwiftUI state during the view update.
      DispatchQueue.main.async { [weak self] in
        guard let self, pendingFocusRequest == request, isEditable else { return }
        if request.isInitial, hasFocusedOnce {
          pendingFocusRequest = nil
          return
        }
        if window?.firstResponder !== self {
          window?.makeFirstResponder(self)
        } else {
          pendingFocusRequest = nil
        }
      }
    }

    override internal func draw(_: NSRect) {
      // The boxes draw the code. This editor only reads the keyboard.
    }

    override internal func drawBackground(in _: NSRect) {
      // A filled editor would cover the boxes.
    }

    override internal func drawInsertionPoint(
      in _: NSRect,
      color _: NSColor,
      turnedOn _: Bool
    ) {
      // The active box border is the caret.
    }

    override internal func drawFocusRingMask() {
      // The boxes show focus. A ring around the editor would cover them.
    }
  }

#endif
