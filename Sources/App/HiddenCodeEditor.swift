// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit

  /// The keyboard editor behind the drawn code boxes.
  ///
  /// The boxes draw the code. This editor reads keys, paste, and
  /// VoiceOver, and it paints nothing: no text, selection, caret, or
  /// focus ring.
  internal final class HiddenCodeEditor: NSTextView {
    /// Tall enough for one line; the width follows the boxes.
    private static let containerHeight: CGFloat = 32

    /// The same mask `NSSecureTextField` returns as its accessibility value.
    private static let concealedBullet = "\u{F79A}"

    override internal var acceptsFirstResponder: Bool { isEditable }

    override internal var focusRingType: NSFocusRingType {
      get { .none }
      set {
        // The boxes show focus. A ring around the editor would cover them.
      }
    }

    /// Whether this editor should take keyboard focus when it can.
    internal var claimsFocus = false

    /// Whether the accessibility value must stay masked.
    internal var concealed = false

    /// Whether the current refusal has already selected the code.
    internal var didSelectRefusal = false

    /// Whether keyboard focus left this editor before SwiftUI caught up.
    internal var yieldedFocus = false

    /// Reports first-responder changes to the SwiftUI field.
    internal var focusChanged: (@MainActor (Bool) -> Void)?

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
      isAutomaticQuoteSubstitutionEnabled = false
      isAutomaticDashSubstitutionEnabled = false
      isAutomaticTextReplacementEnabled = false
      isContinuousSpellCheckingEnabled = false
      isAutomaticSpellingCorrectionEnabled = false
      isAutomaticTextCompletionEnabled = false
      inlinePredictionType = .no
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

    /// Returns the pairing code, or a mask when the code is concealed.
    ///
    /// `NSTextView` treats `setAccessibilityValue` as an edit, so the mask
    /// is returned here and the stored code is left unchanged.
    @objc
    override internal func accessibilityValue() -> String? {
      guard concealed else { return string }
      return String(repeating: Self.concealedBullet, count: string.count)
    }

    @objc
    override internal func accessibilitySelectedText() -> String? {
      guard concealed else { return super.accessibilitySelectedText() }
      let selected = super.accessibilitySelectedText() ?? ""
      return String(repeating: Self.concealedBullet, count: selected.count)
    }

    @objc
    override internal func accessibilityString(for range: NSRange) -> String? {
      guard concealed else { return super.accessibilityString(for: range) }
      return String(repeating: Self.concealedBullet, count: range.length)
    }

    @objc
    override internal func accessibilityAttributedString(
      for range: NSRange
    ) -> NSAttributedString? {
      guard concealed else { return super.accessibilityAttributedString(for: range) }
      let mask = String(repeating: Self.concealedBullet, count: range.length)
      return NSAttributedString(string: mask)
    }

    @objc
    override internal func accessibilityRTF(for range: NSRange) -> Data? {
      guard concealed else { return super.accessibilityRTF(for: range) }
      // A secure field returns no RTF, so the digits cannot be read back.
      return nil
    }

    override internal func copy(_ sender: Any?) {
      guard !concealed else { return }
      super.copy(sender)
    }

    override internal func cut(_ sender: Any?) {
      guard !concealed else { return }
      super.cut(sender)
    }

    override internal func becomeFirstResponder() -> Bool {
      let became = super.becomeFirstResponder()
      if became {
        yieldedFocus = false
        focusChanged?(true)
      }
      return became
    }

    override internal func resignFirstResponder() -> Bool {
      let resigned = super.resignFirstResponder()
      if resigned {
        claimsFocus = false
        yieldedFocus = true
        focusChanged?(false)
      }
      return resigned
    }

    override internal func insertTab(_ sender: Any?) {
      window?.selectNextKeyView(sender)
    }

    override internal func insertBacktab(_ sender: Any?) {
      window?.selectPreviousKeyView(sender)
    }

    override internal func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard claimsFocus else { return }
      // Taking focus here would write SwiftUI state during the view update.
      DispatchQueue.main.async { [weak self] in
        guard let self, claimsFocus else { return }
        window?.makeFirstResponder(self)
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
