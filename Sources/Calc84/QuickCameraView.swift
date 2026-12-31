#if os(iOS)
import SwiftUI
import Combine
import UIKit
import AVFoundation

private final class CameraPreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var orient: ((AVCaptureVideoOrientation) -> Void)?
    var magnify: ((CGFloat) -> Void)?

    @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed else { return }
        magnify?(gesture.scale)
        gesture.scale = 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateOrientation()
    }

    func updateOrientation() {
        guard let orientation = window?.windowScene?.interfaceOrientation else { return }
        let capture: AVCaptureVideoOrientation
        switch orientation {
        case .landscapeLeft: capture = .landscapeLeft
        case .landscapeRight: capture = .landscapeRight
        case .portraitUpsideDown: capture = .portraitUpsideDown
        default: capture = .portrait
        }
        orient?(capture)
        if let connection = preview.connection, connection.isVideoOrientationSupported,
           connection.videoOrientation != capture {
            connection.videoOrientation = capture
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let camera: QuickCamera

    func makeUIView(context: Context) -> CameraPreviewSurface {
        let surface = CameraPreviewSurface()
        surface.orient = { [weak camera] in camera?.orientation = $0 }
        surface.magnify = { [weak camera] scale in
            guard let camera, let zoom = camera.zoom.state else { return }
            camera.setZoom(zoom.pinching(by: scale).value)
        }
        surface.addGestureRecognizer(UIPinchGestureRecognizer(target: surface, action: #selector(CameraPreviewSurface.pinch(_:))))
        surface.preview.videoGravity = .resizeAspectFill
        surface.preview.session = camera.session
        return surface
    }

    func updateUIView(_ surface: CameraPreviewSurface, context: Context) {
        surface.updateOrientation()
    }

    static func dismantleUIView(_ surface: CameraPreviewSurface, coordinator: ()) {
        surface.orient = nil
        surface.magnify = nil
        surface.preview.session = nil
    }
}

struct QuickCameraView: View {
    @ObservedObject var camera: QuickCamera
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    private var recording: Bool { camera.phase == .recording }
    private var available: Bool { camera.phase == .ready }
    private var unavailable: Bool { camera.phase == .unavailable || camera.phase == .denied }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            if unavailable {
                VStack(alignment: .leading) {
                    done
                    GeometryReader { space in
                        ScrollView {
                            ContentUnavailableView(
                                camera.phase == .denied ? "Camera Access Off" : "Camera Unavailable",
                                systemImage: "camera",
                                description: Text(camera.phase == .denied
                                    ? "Allow camera access for Calc84 in Settings."
                                    : "Finish setup or try again when the camera is available."))
                                .frame(minHeight: space.size.height)
                        }.scrollBounceBehavior(.basedOnSize)
                    }
                }.padding(16)
            } else if size.width > size.height {
                HStack(spacing: 12) {
                    finder
                    controls(landscape: true).frame(width: min(212, size.width * 0.35))
                }
            } else {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    finder.frame(height: min(size.width * 4 / 3, max(144, size.height - 184)))
                    controls(landscape: false).frame(height: 184)
                    Spacer(minLength: 0)
                }
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        // Keep the escape gesture on a container, with the individual
        // controls still reachable by VoiceOver and Switch Control.
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { camera.done() }
        .onAppear { camera.launch() }
        .onDisappear { camera.close() }
        .onChange(of: camera.phase) { _, state in
            guard state == .closed else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { dismiss() }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active { camera.activate() }
            else { camera.deactivate(background: phase == .background) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification,
                                                        object: camera.session).receive(on: RunLoop.main)) { _ in camera.close() }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification,
                                                        object: camera.session).receive(on: RunLoop.main)) { _ in camera.close() }
        .alert("Camera", isPresented: Binding(get: { camera.notice != nil },
                                              set: { if !$0 { camera.notice = nil } })) {
            Button("OK", role: .cancel) { camera.notice = nil }
        } message: { Text(camera.notice ?? "") }
    }

    private var done: some View {
        Button { camera.done() } label: {
            Text("Done")
                .font(.body.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 16).frame(minWidth: 44, minHeight: 44)
                .background(unavailable ? Color.white.opacity(0.14) : .black.opacity(0.72), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("camera.done")
    }

    private var finder: some View {
        ZStack {
            Color.black
            // Attach only after authorization. Keep the same preview layer
            // during a mode or camera switch so it needn't reconnect.
            if camera.hasPreview {
                CameraPreview(camera: camera).accessibilityHidden(true)
            } else if camera.phase != .closed {
                ProgressView().tint(.white).accessibilityLabel("Opening camera")
            }
            VStack(spacing: 8) {
                ZStack {
                    HStack { done; Spacer() }
                    if recording {
                        TimelineView(.periodic(from: camera.started, by: 1)) { context in
                            let seconds = max(0, Int(context.date.timeIntervalSince(camera.started)))
                            HStack(spacing: 8) {
                                Circle().fill(.white).frame(width: 9, height: 9)
                                Text(verbatim: String(format: "%02d:%02d", seconds / 60, seconds % 60))
                                    .monospacedDigit()
                            }
                            .font(.body.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Color(red: 0.76, green: 0.05, blue: 0.13), in: Capsule())
                            .accessibilityElement(children: .combine)
                        }
                    } else if camera.saved {
                        Text("Saved").padding(.horizontal, 16).frame(minHeight: 44)
                            .background(.black.opacity(0.75), in: Capsule())
                    }
                }
                Spacer()
                if available || recording || camera.phase == .starting || camera.phase == .saving {
                    CameraZoomControls(readout: camera.zoom, silent: camera.silent) { value, animated in
                        camera.setZoom(value, animated: animated)
                    }
                    .disabled(!available && !recording)
                }
            }.padding(16)
        }.clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var mode: some View {
        Group {
            if recording {
                Text("Recording").font(.body.weight(.semibold))
            } else if camera.phase == .saving || camera.phase == .starting {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text(camera.phase == .saving ? "Saving…" : "Starting…")
                }.accessibilityElement(children: .combine)
            } else {
                HStack(spacing: 0) {
                    modeButton("Photo", movie: false)
                    modeButton("Video", movie: true)
                }
                .padding(3)
                .background(.white.opacity(0.09), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 1))
                .frame(maxWidth: 204)
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(minHeight: 50)
    }

    private func modeButton(_ title: LocalizedStringKey, movie: Bool) -> some View {
        Button {
            camera.chooseVideo(movie)
        } label: {
            Text(title).lineLimit(1).minimumScaleFactor(0.75)
                .font(.body.weight(camera.movie == movie ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.white.opacity(camera.movie == movie ? 0.22 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(camera.movie == movie ? .isSelected : [])
        .disabled(!available)
    }

    private var flip: some View {
        Button { camera.flip() } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 24, weight: .medium))
                .frame(width: 56, height: 56)
                .background(.white.opacity(0.14), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1))
        }
        .accessibilityLabel("Switch cameras")
        .disabled(!available).opacity(available ? 1 : 0).accessibilityHidden(!available)
    }

    private var shutter: some View {
        Button { camera.shutter() } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4)
                if recording {
                    RoundedRectangle(cornerRadius: 8).fill(.red).frame(width: 38, height: 38)
                } else {
                    Circle().fill(camera.movie ? Color.red : Color.white).padding(9)
                }
            }.frame(width: 92, height: 92).contentShape(Circle())
        }
        .accessibilityLabel(recording ? "Stop recording" : camera.movie ? "Record video" : "Take photo")
        .disabled(!available && !recording).opacity(available || recording ? 1 : 0.5)
    }

    private func controls(landscape: Bool) -> some View {
        VStack(spacing: 16) {
            mode
            if landscape {
                shutter
                flip
            } else {
                shutter.frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { flip.padding(.trailing, 48) }
            }
        }.buttonStyle(.plain)
    }
}
#endif
