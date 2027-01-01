// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if os(macOS) || os(iOS)

  import SwiftUI

  /// A short code typed one character per box.
  ///
  /// A text field reads the keyboard and pastes; the boxes draw what it
  /// holds. The field stays visible to VoiceOver and Full Keyboard
  /// Access under its own label, and the boxes are drawing only. The
  /// last character submits on its own. A refusal turns the boxes red
  /// and, unless motion is reduced, shakes them; any edit clears it.
  internal struct CodeBoxesField: View {
    /// The sideways nudge a refusal draws.
    private struct Shake: GeometryEffect {
      /// How far the row swings, in points.
      private static let amplitude: CGFloat = 8

      /// Sine phase per refusal, in half-turns: six half-turns is
      /// three full swings.
      private static let halfTurns: CGFloat = 6

      /// Counts refusals; animating to the next integer plays one
      /// shake.
      var animatableData: CGFloat

      func effectValue(size _: CGSize) -> ProjectionTransform {
        ProjectionTransform(
          CGAffineTransform(
            translationX: Self.amplitude * sin(animatableData * Self.halfTurns * .pi), y: 0))
      }
    }

    /// What one edit leaves in the field.
    internal struct Edit: Equatable {
      /// The characters kept.
      internal let text: String

      /// Whether this edit filled the last box.
      internal let completes: Bool
    }

    private static let boxSpacing: CGFloat = 6
    private static let groupGap: CGFloat = 14
    private static let boxCorner: CGFloat = 6
    private static let boxBorder: CGFloat = 1
    private static let disabledOpacity: Double = 0.5
    private static let minimumCharacterScale: CGFloat = 0.5

    /// The heavier border on the box the next character lands in.
    private static let activeBoxBorder: CGFloat = 2

    /// The spoken name of the field.
    internal let label: String

    /// The field's identifier for tests.
    internal let identifier: String

    /// What the row shows before the boxes, if anything.
    internal let caption: String?

    /// How many characters the code holds.
    internal let length: Int

    /// Boxes per group; groups are drawn apart, as the code is printed.
    internal let groupSize: Int?

    /// Conceal credentials and leave pairing codes visible.
    internal var concealed: Bool = false

    @Binding internal var text: String

    /// Whether the last code was refused.
    @Binding internal var refused: Bool

    /// What a typed string keeps.
    internal let filter: (String) -> String

    /// Called once with the code when the last box fills.
    internal let onComplete: (String) -> Void

    /// Called on Return.
    internal var onSubmit: (() -> Void)?

    #if os(iOS)
      internal var keyboardType: UIKeyboardType = .asciiCapable
    #endif

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    @Environment(\.isEnabled)
    private var isEnabled

    #if os(iOS)
      @ScaledMetric(relativeTo: .title)
      private var boxWidth: CGFloat = 52
      @ScaledMetric(relativeTo: .title)
      private var boxHeight: CGFloat = 64
    #else
      @ScaledMetric(relativeTo: .title3)
      private var boxWidth: CGFloat = 32
      @ScaledMetric(relativeTo: .title3)
      private var boxHeight: CGFloat = 40
    #endif

    @State private var shakes: CGFloat = 0
    @FocusState private var fieldFocused: Bool
    #if os(macOS)
      @State private var editorFocused = false
      @State private var focusRequest = 0
    #endif

    private var focused: Bool {
      #if os(macOS)
        concealed ? fieldFocused : editorFocused
      #else
        fieldFocused
      #endif
    }

    internal var body: some View {
      HStack(spacing: Self.boxSpacing) {
        if let caption {
          Text(verbatim: caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Spacer()
        }
        boxes
          .overlay {
            editor
              .onChange(of: text) { previous, typed in
                apply(Self.edit(from: previous, to: typed, length: length, filter: filter))
              }
          }
      }
      .modifier(Shake(animatableData: shakes))
      .contentShape(.rect)
      .onTapGesture { requestFocus() }
      .onAppear {
        requestFocus()
        if refused, !reduceMotion {
          withAnimation { shakes += 1 }
        }
      }
      #if os(macOS)
        .task {
          // Yields for the window to settle and become key so the first box
          // receives keyboard focus when the field appears.
          await InitialFieldFocus.settle()
          requestFocus()
        }
      #endif
      .onChange(of: isEnabled) { _, enabled in
        guard enabled else { return }
        requestFocus()
      }
      .onChange(of: refused) { _, isRefused in
        guard isRefused else { return }
        requestFocus()
        if !reduceMotion {
          withAnimation { shakes += 1 }
        }
      }
    }

    /// The keyboard field drawn over the boxes.
    ///
    /// A transparent mask would keep the boxes clear and also stop
    /// macOS from focusing the editor. On the Mac, concealed codes keep
    /// `SecureField` so AppKit's secure input, accessibility masking,
    /// and clipboard protections apply natively; visible pairing codes
    /// use `CodeBoxEditor` so a refused selection never paints over the
    /// first boxes.
    @ViewBuilder private var editor: some View {
      #if os(macOS)
        if concealed {
          nativeInput
        } else {
          CodeBoxEditor(
            text: $text,
            isFocused: $editorFocused,
            focusRequest: focusRequest,
            label: label,
            identifier: identifier,
            hint: String(localized: "\(length) characters"),
            isEnabled: isEnabled,
            refused: refused,
            onSubmit: { onSubmit?() }
          )
        }
      #else
        nativeInput
      #endif
    }

    private var nativeInput: some View {
      input
        .textFieldStyle(.plain)
        .labelsHidden()
        .foregroundStyle(.clear)
        .tint(.clear)
        #if os(iOS)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .keyboardType(keyboardType)
          .textInputAutocapitalization(.characters)
        #endif
        .autocorrectionDisabled()
        .writingToolsBehavior(.disabled)
        .focused($fieldFocused)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
        .accessibilityHint(Text(String(localized: "\(length) characters")))
        .onSubmit { onSubmit?() }
    }

    @ViewBuilder private var input: some View {
      if concealed {
        SecureField("", text: $text)
      } else {
        TextField("", text: $text)
      }
    }

    private var boxes: some View {
      HStack(spacing: Self.boxSpacing) {
        ForEach(0..<length, id: \.self) { index in
          if index > 0, let groupSize, index.isMultiple(of: groupSize) {
            Spacer()
              .frame(width: Self.groupGap - Self.boxSpacing)
          }
          box(at: index)
        }
      }
      // Mirror the caption, but keep the code in its printed order.
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityHidden(true)
    }

    // MARK: Static Functions

    /// What an edit from `previous` to `typed` keeps, and whether it
    /// fills the last box.
    nonisolated internal static func edit(
      from previous: String,
      to typed: String,
      length: Int,
      filter: (String) -> String
    ) -> Edit {
      let kept = String(filter(typed).prefix(length))
      #if os(iOS)
        // A stray key or rejected paste leaves the pairs already entered intact.
        if kept.isEmpty, !typed.isEmpty {
          return Edit(text: previous, completes: false)
        }
      #endif
      return Edit(text: kept, completes: kept.count == length && previous.count < length)
    }

    // MARK: Functions

    private func requestFocus() {
      #if os(macOS)
        if concealed { fieldFocused = true } else { focusRequest += 1 }
      #else
        fieldFocused = true
      #endif
    }

    private func apply(_ edit: Edit) {
      if edit.text != text {
        text = edit.text
      }
      if refused {
        refused = false
      }
      if edit.completes {
        onComplete(edit.text)
      }
    }

    /// One box: its frame, and the character once typed.
    ///
    /// The box the next character lands in carries the accent color -
    /// focus is shown in the accent, never in a verdict color, so
    /// where to type and how it went stay two different signals.
    private func box(at index: Int) -> some View {
      ZStack {
        RoundedRectangle(cornerRadius: Self.boxCorner)
          #if os(iOS)
            .fill(groupSize == nil ? Color(.secondarySystemGroupedBackground) : Color.clear)
            .strokeBorder(borderStyle(at: index), lineWidth: borderWidth(at: index))
            .frame(maxWidth: boxWidth)
            .frame(height: groupSize == nil ? boxHeight : boxWidth)
          #else
            .strokeBorder(borderStyle(at: index), lineWidth: borderWidth(at: index))
            .frame(width: boxWidth, height: groupSize == nil ? boxHeight : boxWidth)
          #endif
        if let character = character(at: index) {
          Text(verbatim: character)
            #if os(iOS)
              .font(.title.monospaced().weight(.medium))
              .lineLimit(1)
              .minimumScaleFactor(Self.minimumCharacterScale)
            #else
              .font(
                groupSize == nil ? .title3.monospacedDigit() : .title2.monospaced().weight(.medium))
            #endif
            .foregroundStyle(refused ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
        }
      }
      .opacity(isEnabled ? 1 : Self.disabledOpacity)
    }

    /// Red when refused, the accent where the next character lands,
    /// and the secondary color otherwise, which keeps every box edge
    /// visible against the window.
    private func borderStyle(at index: Int) -> AnyShapeStyle {
      if refused {
        AnyShapeStyle(.red)
      } else if focused, index == text.count {
        AnyShapeStyle(.tint)
      } else {
        AnyShapeStyle(.secondary)
      }
    }

    private func borderWidth(at index: Int) -> CGFloat {
      if focused, !refused, index == text.count {
        Self.activeBoxBorder
      } else {
        Self.boxBorder
      }
    }

    private func character(at index: Int) -> String? {
      guard index < text.count else { return nil }
      return concealed ? "\u{2022}" : String(Array(text)[index])
    }
  }

#endif
