# App Store Screenshot Design System & Generation Pipeline

This document defines the architecture, design principles, mathematical geometry, and operational procedures for producing App Store marketing screenshots for RefineID on macOS, iOS, and iPadOS.

For the practical operator runbook and command cheat sheet, see [`Metadata/screenshots/README.md`](../Metadata/screenshots/README.md).

---

## 1. Design Rationale and Philosophy

Raw device screenshots without framing or context underperform in conversion on the App Store:
- They lack clear value propositions explaining *why* the citizen needs this app.
- Status bar artifacts (varying battery percentages, random clock times, carrier names) introduce visual noise and look unpolished.
- iPad simulator status bars show localized calendar dates (e.g. `Sat 26. Sep`) which make screenshots age immediately.
- Bottom areas of many application screens contain dead space or secondary controls that distract from the main functional flow.

RefineID employs a **framed marketing presentation model**:
1. **Curated Wallpaper Canvas**: Official Golden Gate dark wallpaper creates a premium, unified brand aesthetic across all Apple platforms.
2. **Gradient Top Veil**: An upper dark linear gradient (`0.90 -> 0.50 -> 0.0` alpha) provides high contrast for typography regardless of underlying wallpaper brightness.
3. **Hardware-Accurate Device Bezels**: Metallic dark device bezels, 1.5 pt highlight strokes, and deep ambient drop shadows evoke a physical device in the user's hand.
4. **Top-Anchored Visual Alignment**: Headlines across carousel slides begin at the exact same horizontal baseline, eliminating vertical jumping when users swipe through the store.
5. **Screen Bottom Bleed / Cropping**: Trimming non-essential lower areas elevates the primary card and document signing interfaces, eliminating wasted space.

---

## 2. Technical Specifications & Gate Invariants

Every file generated under `$TMPDIR/refineid-apple-cache-<uid>/<dev>-<ino>/store-screenshots/output/` must strictly pass App Store Connect submission requirements:

| Invariant | Specification | Verification Method |
| :--- | :--- | :--- |
| **Alpha Channel** | **Strictly 0% alpha (`hasAlpha: no`)** | `sips -g hasAlpha <file>` must return `no` |
| **Color Space** | **sRGB IEC61966-2.1** | Built using `CGColorSpace(name: CGColorSpace.sRGB)` |
| **Bit Depth** | **8 bits per channel (24/32-bit pixel)** | `CGImageAlphaInfo.noneSkipLast` |
| **macOS Canvas** | **2880 × 1800 px** (`APP_DESKTOP`) | Exact 16:10 aspect ratio |
| **iPhone Canvas** | **1290 × 2796 px** (`APP_IPHONE_67`) | Exact iPhone 6.7″ / 6.9″ portrait |
| **iPad Canvas** | **2048 × 2732 px** (`APP_IPAD_PRO_3GEN_129`)| Exact iPad Pro 12.9″ / 13″ portrait |
| **Status Bar Time**| **9:41** | `simctl status_bar override --time 9:41` |
| **Status Bar Battery** | **100% charged** | `simctl status_bar override --batteryState charged` |
| **iPad Date Sanitization** | **Timeless clock only** | Programmatically patched status bar date area |
| **Diagnostics Suppression**| **No debug UI** | Launch argument `--hide-diagnostics` |
| **Data Privacy** | **Synthetic data only** | Virtual card identities (`ESIMERKKI ERJA`) |

---

## 3. Spatial Geometry & Harmonized Layout Metrics

The [renderer](../Scripts/generate-store-screenshots.swift) uses one catalog for all
three platforms. Each translation specifies its typography. The renderer measures
the title using the same font and column width used for drawing. A wrapped title
uses the second anchor in the table. The Mac reserves a fixed caption area so
the window stays in place across slides.

| Layout in pixels | iPhone | iPad |
| --- | ---: | ---: |
| Top margin | 236 | 280 |
| Caption gap, single line | 64 | 72 |
| Caption gap, wrapped | 56 | 64 |
| Screen bottom, single line | 330 | 580 |
| Screen bottom, wrapped | 250 | 520 |
| Crop height from top of native capture | 1920 | 1340 |
| Displayed screen width | 1160 | 1860 |
| Screen corner radius | 56 | 44 |

The displayed height follows from the crop's aspect ratio. A mismatched simulator
size, incomplete PNG or overlap between the caption and device stops composition
before any slide in the batch is replaced. A selected wallpaper or an existing
`assets/golden-gate-dark.png` must be readable. The composer tries system
wallpapers only when neither has been provided. Each completed image is written
atomically. A filesystem error stops the command and may leave previously written
images from that batch in place.

Run `swift Scripts/TestArtwork.swift` to exercise the composer on synthetic images
in a temporary directory. The release gate runs this check. Distinct color bands
verify the input language, screen and crop on the full matrix and a selected iPhone
run. It requires no simulator, screen capture or store access.

---

## 4. Operational Workflow: Updating Screenshots

When application visuals, fonts, views, or themes change, run one command:

```sh
Scripts/apple-app-store-connect-release-manager.swift capture-screenshots
```

```mermaid
flowchart TD
    A["Application UI Changed"] --> B["<code>capture-screenshots</code>"]
    B --> C["Mac window and iPhone and iPad simulator captures<br/>(demonstration state, synthetic identity, every locale)"]
    C --> D["Raw captures in <code>store-screenshots/output/assets/</code> (under <code>$TMPDIR</code>)"]
    D --> E["Composition by <code>Scripts/generate-store-screenshots.swift</code><br/>(wallpaper extracted from macOS dark aerial)"]
    E --> F["Size, alpha and count checks"]
    F --> G["Upload directly via <code>screenshots</code> command (not committed to Git)"]
```

[`Metadata/screenshots/README.md`](../Metadata/screenshots/README.md) lists the
screens, their demonstration states, and how to narrow a run to one platform
or locale.

Upload to App Store Connect when cutting a candidate:
```sh
Scripts/apple-app-store-connect-release-manager.swift screenshots ios <version>
Scripts/apple-app-store-connect-release-manager.swift screenshots macos <version>
```
