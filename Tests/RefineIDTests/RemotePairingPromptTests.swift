// Copyright Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) && REFINEID_REMOTE_CARD

  import AppKit
  import CardCore
  import SwiftUI
  import Testing

  @testable import RefineIDTestHost

  /// The phone code keeps only what a code holds.
  @MainActor
  @Suite(.serialized, SharedDemoStateScope())
  internal struct RemotePairingPromptTests {
    internal enum Input: CaseIterable {
      case typing
      case paste
    }

    @MainActor
    @Observable
    fileprivate final class Entry {
      var text = ""
      var refused = false
      var submissions: [String] = []
    }

    private static let pairingSize = CGSize(width: 250, height: 32)

    private static func input(in view: NSView) -> HiddenCodeEditor? {
      if let editor = view as? HiddenCodeEditor { return editor }
      return view.subviews.lazy.compactMap { input(in: $0) }.first
    }

    /// Exercise completion in the native editor with a private pasteboard.
    ///
    /// Only the UI tests exercise automatic focus in the live window.
    @Test(arguments: Input.allCases)
    internal func completeCodeSubmitsOnce(_ input: Input) async throws {
      @Bindable var entry = Entry()
      let boxes = CodeBoxesField(
        label: "Test", identifier: "codeInput",
        caption: "Phone pairing code:", length: RappPairingCode.codeLength,
        groupSize: RappPairingCode.groupSize, text: $entry.text, refused: .constant(false),
        filter: RemotePairingPromptView.limitedCode,
        onComplete: { entry.submissions.append($0) })
      let width = MacVoiceOverJourneysTests.WindowMetrics.width
      let hosting = NSHostingView(rootView: boxes.frame(width: width).padding())
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
        styleMask: .titled, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = hosting
      defer {
        window.endEditing(for: nil)
        window.close()
      }
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      await InitialFieldFocus.settle()
      let editor = try #require(Self.input(in: hosting))
      #expect(window.makeFirstResponder(editor))
      editor.selectAll(nil)
      switch input {
      case .typing:
        editor.insertText("7KX4M", replacementRange: editor.selectedRange())
        await InitialFieldFocus.settle()
        #expect(entry.text == "7KX4M")
        #expect(entry.submissions.isEmpty)
        editor.insertText("9", replacementRange: editor.selectedRange())

      case .paste:
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("7K X4 M9", forType: .string)
        #expect(editor.readSelection(from: pasteboard))
      }
      await InitialFieldFocus.settle()
      #expect(entry.text == "7KX4M9")
      #expect(entry.submissions == ["7KX4M9"])
    }

    @Test
    internal func tabLeavesTheCodeFieldEmpty() async throws {
      @Bindable var entry = Entry()
      let boxes = CodeBoxesField(
        label: "Test", identifier: "codeInput",
        caption: "Phone pairing code:", length: RappPairingCode.codeLength,
        groupSize: RappPairingCode.groupSize, text: $entry.text, refused: .constant(false),
        filter: RemotePairingPromptView.limitedCode,
        onComplete: { entry.submissions.append($0) })
      let hosting = NSHostingView(rootView: boxes.padding())
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
        styleMask: .titled, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = hosting
      defer {
        window.endEditing(for: nil)
        window.close()
      }
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      await InitialFieldFocus.settle()
      let editor = try #require(Self.input(in: hosting))
      #expect(window.makeFirstResponder(editor))
      editor.insertTab(nil)
      editor.insertTabIgnoringFieldEditor(nil)
      #expect(!editor.string.contains("\t"))
      #expect(entry.text.isEmpty)
      #expect(entry.submissions.isEmpty)
      let delegate = try #require(editor.delegate)
      #expect(
        delegate.textView?(
          editor, doCommandBy: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))) == true
      )
      #expect(
        delegate.textView?(
          editor, doCommandBy: #selector(NSResponder.insertLineBreak(_:))) == true)
      #expect(entry.submissions.isEmpty)
    }

    @Test
    internal func delayedInitialFocusDoesNotReclaimAfterLeaving() async throws {
      @Bindable var entry = Entry()
      let boxes = CodeBoxesField(
        label: "Test", identifier: "codeInput",
        caption: "Phone pairing code:", length: RappPairingCode.codeLength,
        groupSize: RappPairingCode.groupSize, text: $entry.text, refused: $entry.refused,
        filter: RemotePairingPromptView.limitedCode,
        onComplete: { entry.submissions.append($0) })
      let hosting = NSHostingView(rootView: boxes.padding())
      let container = NSView(frame: NSRect(origin: .zero, size: hosting.fittingSize))
      hosting.frame = container.bounds
      let sibling = NSTextField(frame: NSRect(x: 0, y: 0, width: 40, height: 24))
      container.addSubview(hosting)
      container.addSubview(sibling)
      let window = NSWindow(
        contentRect: container.bounds,
        styleMask: .titled, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = container
      defer {
        window.endEditing(for: nil)
        window.close()
      }
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
      }
      let editor = try #require(Self.input(in: hosting))
      // Ensure the field focused once, then move focus away before settle() finishes.
      #expect(window.makeFirstResponder(editor))
      #expect(window.makeFirstResponder(sibling))
      #expect(window.firstResponder !== editor)
      await InitialFieldFocus.settle()
      await InitialFieldFocus.settle()
      #expect(window.firstResponder !== editor)
    }

    @Test
    internal func immediateRefusalRefocusesAfterYieldingFocus() async throws {
      @Bindable var entry = Entry()
      entry.text = "7KX4M9"
      let boxes = CodeBoxesField(
        label: "Test", identifier: "codeInput",
        caption: "Phone pairing code:", length: RappPairingCode.codeLength,
        groupSize: RappPairingCode.groupSize, text: $entry.text, refused: $entry.refused,
        filter: RemotePairingPromptView.limitedCode,
        onComplete: { entry.submissions.append($0) })
      let hosting = NSHostingView(rootView: boxes.padding())
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
        styleMask: .titled, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = hosting
      defer {
        window.endEditing(for: nil)
        window.close()
      }
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      await InitialFieldFocus.settle()
      let editor = try #require(Self.input(in: hosting))
      #expect(window.makeFirstResponder(editor))
      // Yield focus and trigger a refusal before the async resign update runs.
      #expect(window.makeFirstResponder(nil))
      entry.refused = true
      hosting.layoutSubtreeIfNeeded()
      await InitialFieldFocus.settle()
      #expect(window.firstResponder === editor)
      #expect(editor.selectedRange() == NSRange(location: 0, length: RappPairingCode.codeLength))
    }

    @Test
    internal func returnOnADisabledFieldDoesNotSubmit() async throws {
      @Bindable var entry = Entry()
      let boxes = CodeBoxesField(
        label: "Test", identifier: "codeInput",
        caption: "Phone pairing code:", length: RappPairingCode.codeLength,
        groupSize: RappPairingCode.groupSize, text: $entry.text, refused: .constant(false),
        filter: RemotePairingPromptView.limitedCode,
        onComplete: { entry.submissions.append($0) },
        onSubmit: { entry.submissions.append(entry.text) }
      )
      .disabled(true)
      let hosting = NSHostingView(rootView: boxes.padding())
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
        styleMask: .titled, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = hosting
      defer {
        window.endEditing(for: nil)
        window.close()
      }
      hosting.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      await InitialFieldFocus.settle()
      let editor = try #require(Self.input(in: hosting))
      #expect(!editor.isEditable)
      #expect(!editor.acceptsFirstResponder)
      _ = editor.delegate?.textView?(
        editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
      #expect(entry.submissions.isEmpty)
    }

    @Test
    internal func codeEntryKeepsItsSizeWhenFilled() {
      let accessNumberSize = CGSize(width: 222, height: 40)
      for (group, value, expected) in [
        (RappPairingCode.groupSize as Int?, "", Self.pairingSize),
        (RappPairingCode.groupSize, "W8MW82", Self.pairingSize),
        (nil, "", accessNumberSize),
      ] {
        let boxes = CodeBoxesField(
          label: "Test", identifier: "codeLayout",
          caption: nil, length: RappPairingCode.codeLength,
          groupSize: group, text: .constant(value), refused: .constant(false),
          filter: { $0 }, onComplete: { _ in Issue.record("Rendering submitted a code") }
        )
        .fixedSize()
        #expect(NSHostingView(rootView: boxes).fittingSize == expected)
      }
    }

    @Test
    internal func inlinePromptFitsTheReaderRow() throws {
      for direction in [LayoutDirection.leftToRight, .rightToLeft] {
        let prompt = RemotePairingPromptView()
          .environment(\.layoutDirection, direction)
          .frame(width: MacVoiceOverJourneysTests.WindowMetrics.width)
          .background(.background)
        let view = NSHostingView(rootView: prompt)
        view.setFrameSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        #expect(view.bounds.height == Self.pairingSize.height)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        Attachment.record(png, named: "pairing-\(direction).png")
      }
    }

    @Test
    internal func typedCodeIsCanonicalized() {
      #expect(RemotePairingPromptView.limitedCode("7kx4m9") == "7KX4M9")
      #expect(RemotePairingPromptView.limitedCode("7K X4-M9") == "7KX4M9")
      #expect(RemotePairingPromptView.limitedCode("ol").isEmpty)
      #expect(RemotePairingPromptView.limitedCode("7KoX4") == "7KX4")
    }

    @Test
    internal func strayCharactersAreDroppedAlone() {
      #expect(RemotePairingPromptView.limitedCode("7K!X4") == "7KX4")
      #expect(RemotePairingPromptView.limitedCode("7KUX4") == "7KX4")
    }

    @Test
    internal func typedCodeStopsAtItsLength() {
      #expect(RemotePairingPromptView.limitedCode("7KX4M9AB") == "7KX4M9")
    }
  }

#endif
