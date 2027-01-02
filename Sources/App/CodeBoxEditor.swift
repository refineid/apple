// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS)

  import AppKit
  import SwiftUI

  /// Keyboard entry for `CodeBoxesField` on the Mac.
  ///
  /// The editor fills the boxes and stays a text field to VoiceOver.
  /// Focus is requested through a monotonic token so leaving the field
  /// never pulls focus back, while a later tap, refusal, or re-enable
  /// always takes focus cleanly.
  internal struct CodeBoxEditor: NSViewRepresentable {
    /// A focus request from SwiftUI to the AppKit editor.
    internal struct FocusRequest: Equatable {
      /// Monotonic token for deduplicating requests across updates.
      internal let token: Int

      /// Initial appearance requests yield once the field has focused.
      internal let isInitial: Bool
    }

    /// Forwards edits, Return, and first-responder state to SwiftUI.
    internal final class Coordinator: NSObject, NSTextViewDelegate {
      internal var parent: CodeBoxEditor
      internal var isDismantled = false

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
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
          guard parent.isEnabled else { return false }
          parent.onSubmit()
          return true
        }
        if commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
          || commandSelector == #selector(NSResponder.insertLineBreak(_:))
        {
          return true
        }
        return false
      }

      /// Writes the editor's live first-responder state back to SwiftUI
      /// after the current view update.
      @MainActor
      internal func publishFocus(of editor: HiddenCodeEditor) {
        DispatchQueue.main.async { [weak self, weak editor] in
          guard let self, !isDismantled, let editor, let window = editor.window else { return }
          let actual = window.firstResponder === editor
          if parent.isFocused != actual {
            parent.isFocused = actual
          }
        }
      }
    }

    @Binding internal var text: String
    @Binding internal var isFocused: Bool
    internal let focusRequest: FocusRequest
    internal let label: String
    internal let identifier: String
    internal let hint: String
    internal let isEnabled: Bool
    internal let refused: Bool
    internal let onSubmit: () -> Void

    internal static func dismantleNSView(
      _ editor: HiddenCodeEditor,
      coordinator: Coordinator
    ) {
      coordinator.isDismantled = true
      editor.delegate = nil
      editor.focusChanged = nil
      editor.pendingFocusRequest = nil
    }

    internal func makeCoordinator() -> Coordinator {
      Coordinator(parent: self)
    }

    internal func makeNSView(context: Context) -> HiddenCodeEditor {
      let editor = HiddenCodeEditor(frame: .zero, textContainer: nil)
      editor.delegate = context.coordinator
      editor.isEditable = isEnabled
      editor.isSelectable = isEnabled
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
      if editor.string != text {
        // Setting the string notifies the delegate. That write would
        // change SwiftUI state during the view update.
        editor.delegate = nil
        editor.string = text
        editor.delegate = context.coordinator
      }
      applyAccessibility(to: editor)
      bindFocus(of: editor, to: context.coordinator)
      syncFocus(on: editor)
      syncRefusal(on: editor)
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
      guard isEnabled else {
        editor.handledFocusRequest = focusRequest.token
        editor.pendingFocusRequest = nil
        resignIfDisabled(editor)
        return
      }
      guard focusRequest.token != editor.handledFocusRequest else { return }
      editor.handledFocusRequest = focusRequest.token
      guard !focusRequest.isInitial || !editor.hasFocusedOnce else { return }
      let request = focusRequest
      editor.pendingFocusRequest = request
      // The window may not be key yet when the field appears.
      DispatchQueue.main.async { [weak editor] in
        guard let editor, editor.pendingFocusRequest == request, editor.isEditable,
          let window = editor.window
        else { return }
        if request.isInitial, editor.hasFocusedOnce {
          editor.pendingFocusRequest = nil
          return
        }
        if window.firstResponder !== editor {
          window.makeFirstResponder(editor)
        } else {
          editor.pendingFocusRequest = nil
        }
      }
    }

    private func resignIfDisabled(_ editor: HiddenCodeEditor) {
      guard !isEnabled, editor.window?.firstResponder === editor else { return }
      DispatchQueue.main.async { [weak editor] in
        guard let editor, !editor.isEditable, editor.window?.firstResponder === editor else {
          return
        }
        editor.window?.makeFirstResponder(nil)
      }
    }

    private func bindFocus(of editor: HiddenCodeEditor, to coordinator: Coordinator) {
      editor.focusChanged = { [weak coordinator] changedEditor in
        MainActor.assumeIsolated {
          coordinator?.publishFocus(of: changedEditor)
        }
      }
    }

    private func applyAccessibility(to editor: HiddenCodeEditor) {
      editor.setAccessibilityElement(true)
      editor.setAccessibilityRole(.textField)
      editor.setAccessibilityLabel(label)
      editor.setAccessibilityIdentifier(identifier)
      editor.setAccessibilityHelp(hint)
      editor.setAccessibilityEnabled(isEnabled)
    }
  }

#endif
