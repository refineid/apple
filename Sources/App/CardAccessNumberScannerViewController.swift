// Copyright 2026 Petri Koistinen
// SPDX-License-Identifier: Apache-2.0

#if REFINEID_LOCAL_CARD && os(iOS)

  @preconcurrency import AVFoundation
  import UIKit

  /// Presents the live preview and controls the owned capture pipeline.
  @MainActor
  internal final class CardAccessNumberScannerViewController:
    UIViewController
  {
    private let pipeline = CardAccessNumberCapturePipeline()
    private let lifecycle = CardScanLifecycle()
    private let onRecognize: @MainActor @Sendable (String) -> Void
    private var torchEnabled = false
    private lazy var previewLayer = AVCaptureVideoPreviewLayer(
      session: pipeline.session)

    /// Creates a scanner that reports one access number.
    internal init(
      onRecognize: @escaping @MainActor @Sendable (String) -> Void
    ) {
      self.onRecognize = onRecognize
      super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    internal required init?(coder _: NSCoder) {
      nil
    }

    private static func cameraAccess() async -> Bool {
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized:
        true

      case .notDetermined:
        await AVCaptureDevice.requestAccess(for: .video)

      case .denied, .restricted:
        false

      @unknown default:
        false
      }
    }

    override internal func viewDidLoad() {
      super.viewDidLoad()
      view.backgroundColor = .black
      previewLayer.videoGravity = .resizeAspectFill
      view.layer.addSublayer(previewLayer)
      view.addGestureRecognizer(
        UITapGestureRecognizer(
          target: self,
          action: #selector(focusOnTap(_:))))
    }

    override internal func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      previewLayer.frame = view.bounds
    }

    override internal func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      guard let appearance = lifecycle.appear() else { return }
      Task { @MainActor [weak self] in
        guard self?.lifecycle.isRequesting(appearance) == true else { return }
        let authorized = await Self.cameraAccess()
        self?.start(appearance, authorized: authorized)
      }
    }

    override internal func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      if lifecycle.disappear() { pipeline.stop() }
    }

    private func start(_ appearance: CardScanLifecycle.Appearance, authorized: Bool) {
      guard
        lifecycle.beginCapture(
          for: appearance, authorized: authorized, configure: pipeline.configure)
      else { return }

      if let connection = previewLayer.connection {
        CardAccessNumberCapturePipeline.orientPortrait(connection)
      }
      pipeline.start(for: appearance) { [weak self] digits in
        guard let self, lifecycle.acceptResult(from: appearance) else { return }
        pipeline.stop()
        onRecognize(digits)
      }
      if torchEnabled { pipeline.setTorchEnabled(true, for: appearance) }
    }

    /// Lets the user recover focus by tapping the small QR code.
    @objc
    private func focusOnTap(_ recognizer: UITapGestureRecognizer) {
      guard let appearance = lifecycle.capture else { return }
      let layerPoint = recognizer.location(in: view)
      let devicePoint = previewLayer.captureDevicePointConverted(
        fromLayerPoint: layerPoint)
      pipeline.focus(at: devicePoint, for: appearance)
    }

    /// Changes the lamp without touching a foreign capture session.
    internal func setTorchEnabled(_ enabled: Bool) {
      torchEnabled = enabled
      if let appearance = lifecycle.capture {
        pipeline.setTorchEnabled(enabled, for: appearance)
      }
    }

    /// Ends all camera work when SwiftUI removes the controller.
    internal func stop() {
      if lifecycle.dismiss() { pipeline.stop() }
    }
  }

#endif
