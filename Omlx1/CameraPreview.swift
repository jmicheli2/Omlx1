//
//  CameraPreview.swift
//  Omlx1
//
//  Live camera viewfinder for the Movies screen.
//

import AVFoundation
import SwiftUI
import UIKit

/// Displays a running `AVCaptureSession` through an `AVCaptureVideoPreviewLayer`.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.backgroundColor = .black
        // Aspect-fit, so the viewfinder shows exactly the frame that is recorded.
        view.previewLayer.videoGravity = .resizeAspect
        view.previewLayer.session = session
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }
}

/// A view backed by a preview layer, which keeps the preview level with the
/// horizon as the device rotates.
final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    /// The backing layer; guaranteed by `layerClass`.
    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The coordinator computes the preview angle from the layer's place
        // in the window, so create it once the view is in one.
        guard window != nil,
              rotationCoordinator == nil,
              let camera = AVCaptureDevice.movieCamera else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera,
                                                              previewLayer: previewLayer)
        rotationCoordinator = coordinator
        // KVO only reports later changes, so apply the current angle first.
        applyPreviewAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                                  options: .new) { [weak self] _, change in
            guard let angle = change.newValue else { return }
            // The coordinator delivers its updates on the main queue.
            MainActor.assumeIsolated {
                self?.applyPreviewAngle(angle)
            }
        }
    }

    private func applyPreviewAngle(_ angle: CGFloat) {
        guard let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }
}
