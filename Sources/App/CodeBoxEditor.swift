// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit
  import SwiftUI

  /// Keyboard entry for `CodeBoxesField` on the Mac.
  ///
  /// The editor fills the boxes and stays a text field to VoiceOver.
  /// A concealed code stays a secure text field, and its accessibility
  /// value stays masked.
  internal struct CodeBoxEditor: NSViewRepresentable {
    /// Forwards edits and Return to the SwiftUI field.
    internal final class Coordinator: NSObject, NSTextViewDelegate {
      internal var parent: CodeBoxEditor

      internal init(parent: CodeBoxEditor) {
        self.parent = parent
      }

      internal func textDidChange(_ notification: Notification) {
        guard let editor = notification.object as? HiddenCodeEditor else { return }
        parent.text = editor.string
      }

      internal func textView(
        _: NSTextView,
        doCommandBy commandSelector: Selector
      ) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)) else {
          return false
        }
        guard parent.isEnabled else { return false }
        parent.onSubmit()
        return true
      }

      /// Writes AppKit focus back to SwiftUI after the current view update.
      @MainActor
      internal func publishFocus(_ focusedNow: Bool) {
        let focus = parent.focused
        DispatchQueue.main.async {
          if focus.wrappedValue != focusedNow {
            focus.wrappedValue = focusedNow
          }
        }
      }
    }

    @Binding internal var text: String
    internal var focused: FocusState<Bool>.Binding
    internal let concealed: Bool
    internal let label: String
    internal let identifier: String
    internal let hint: String
    internal let isEnabled: Bool
    internal let refused: Bool
    internal let isFocused: Bool
    internal let onSubmit: () -> Void

    internal static func dismantleNSView(_ editor: HiddenCodeEditor, coordinator _: Coordinator) {
      editor.delegate = nil
      editor.focusChanged = nil
    }

    internal func makeCoordinator() -> Coordinator {
      Coordinator(parent: self)
    }

    internal func makeNSView(context: Context) -> HiddenCodeEditor {
      let editor = HiddenCodeEditor(frame: .zero, textContainer: nil)
      editor.delegate = context.coordinator
      editor.isEditable = isEnabled
      editor.isSelectable = isEnabled
      editor.concealed = concealed
      bindFocus(of: editor, to: context.coordinator)
      applyAccessibility(to: editor)
      return editor
    }

    internal func sizeThatFits(
      _ proposal: ProposedViewSize,
      nsView _: HiddenCodeEditor,
      context _: Context
    ) -> CGSize? {
      CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    internal func updateNSView(_ editor: HiddenCodeEditor, context: Context) {
      context.coordinator.parent = self
      editor.isEditable = isEnabled
      editor.isSelectable = isEnabled
      editor.concealed = concealed
      if editor.string != text {
        // Setting the string notifies the delegate. That write would
        // change SwiftUI state during the view update.
        editor.delegate = nil
        editor.string = text
        editor.delegate = context.coordinator
      }
      applyAccessibility(to: editor)
      bindFocus(of: editor, to: context.coordinator)
      syncRefusal(on: editor)
      syncFocus(on: editor)
    }

    private func syncRefusal(on editor: HiddenCodeEditor) {
      if refused {
        guard !editor.didSelectRefusal else { return }
        DispatchQueue.main.async {
          guard editor.didSelectRefusal else { return }
          editor.selectAll(nil)
        }
        editor.didSelectRefusal = true
      } else {
        editor.didSelectRefusal = false
      }
    }

    private func syncFocus(on editor: HiddenCodeEditor) {
      let wantsFocus = isFocused && isEnabled
      if !wantsFocus {
        editor.claimsFocus = false
        if !isFocused {
          editor.yieldedFocus = false
        }
        resignIfDisabled(editor)
        return
      }
      // A click or Tab that left the field must not be pulled back while
      // SwiftUI still holds the previous focus value.
      guard !editor.yieldedFocus, !editor.claimsFocus else { return }
      editor.claimsFocus = true
      // The window may not be key yet when the field appears.
      DispatchQueue.main.async {
        guard editor.claimsFocus, editor.isEditable, let window = editor.window else { return }
        if window.firstResponder !== editor {
          window.makeFirstResponder(editor)
        }
      }
    }

    private func resignIfDisabled(_ editor: HiddenCodeEditor) {
      guard !isEnabled, editor.window?.firstResponder === editor else { return }
      DispatchQueue.main.async {
        guard !editor.isEditable, editor.window?.firstResponder === editor else { return }
        editor.window?.makeFirstResponder(nil)
      }
    }

    private func bindFocus(of editor: HiddenCodeEditor, to coordinator: Coordinator) {
      editor.focusChanged = { [weak coordinator] focusedNow in
        MainActor.assumeIsolated {
          coordinator?.publishFocus(focusedNow)
        }
      }
    }

    private func applyAccessibility(to editor: HiddenCodeEditor) {
      editor.setAccessibilityElement(true)
      editor.setAccessibilityRole(.textField)
      editor.setAccessibilitySubrole(concealed ? .secureTextField : nil)
      editor.setAccessibilityLabel(label)
      editor.setAccessibilityIdentifier(identifier)
      editor.setAccessibilityHelp(hint)
      editor.setAccessibilityEnabled(isEnabled)
    }
  }

#endif
