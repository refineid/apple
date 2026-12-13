# Platform deployment floor

RefineID keeps a single deployment floor across all configurations (`Version.xcconfig`, `CardCore/Package.swift`, and `PKCS11Bridge/Package.swift`):

- **iOS:** 26.0 (first release with the required NFC smart-card APIs)
- **macOS:** 26.0

macOS 26 is the last macOS release supporting Intel Macs. Keeping the floor at 26.0 avoids dropping Intel macOS users before there is a compelling reason to move to 27.0.

## Deferred Swift 6.4 runtime primitives (gated on iOS/macOS 27.0)

Several Swift 6.4 standard-library primitives compile only when targeting iOS 27.0 / macOS 27.0 (`only available in macOS 27.0 or newer`). Revisit these when the deployment floor eventually moves to 27.0:

1. **`UniqueArray<UInt8>` + borrowed `Span<UInt8>`** in `CardCore/Sources/CardCore/ZeroizingDigitStore.swift`: replace the Copy-On-Write `[UInt8]` backing store, drop `@unchecked Sendable` where unique ownership suffices, and remove the `ZeroizingDigitStore.swift` carve-out from `raw_byte_array_in_api` in `.swiftlint.yml`.
2. **Compile-time linear `Continuation` (`withContinuation`)**: migrate lexical one-shot callback bridges (such as `Sources/App/RappReaderSessionHolder.swift`) from `withCheckedContinuation`, keeping `CheckedContinuation` only where continuations are stored dynamically (such as `Sources/App/CustodianCardQueue.swift`).
3. **Task cancellation shield (`withTaskCancellationShield`)**: wrap bounded, must-complete async teardown steps (such as RAPP `service_withdrawn` announcements in `Sources/App/PhonePersistentTokenRelay+Stream.swift`) instead of relying on unstructured teardown tasks.
