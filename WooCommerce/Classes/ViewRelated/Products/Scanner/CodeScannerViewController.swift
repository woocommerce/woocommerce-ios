import AVFoundation
import Combine
import os
import Synchronization
import UIKit
import Vision

typealias BarcodeSymbology = VNBarcodeSymbology

struct ScannedBarcode: Equatable, Hashable {
    let payloadStringValue: String
    let symbology: BarcodeSymbology
}

/// Format of the code scanning result with a completion handler of the corresponding return type.
enum ScannedCodeFormat {
    case barcode(completion: (Result<[ScannedBarcode], Error>) -> Void)
    case text(recognitionLevel: VNRequestTextRecognitionLevel?, completion: (Result<[String], Error>) -> Void)
}

/// Starts live stream video for scanning codes (barcodes or text codes).
/// This view controller is meant to be embedded as a child view controller for navigation customization.
final class CodeScannerViewController: UIViewController {
    @IBOutlet private weak var videoOutputImageView: UIImageView!

    // Subviews of `videoOutputImageView`.
    private var previewLayer: AVCaptureVideoPreviewLayer?
    @IBOutlet private weak var topDimmingView: UIView!
    @IBOutlet private weak var scanAreaView: UIView!
    @IBOutlet private weak var instructionLabel: PaddedLabel!
    @IBOutlet private weak var bottomDimmingView: UIView!
    @IBOutlet private weak var cancelButton: UIButton!
    @IBOutlet private weak var swapCameraButton: UIButton!

    // > Delegate any interaction with the AVCaptureSession—including its inputs and outputs—to a
    // > dedicated serial dispatch queue, so that the interaction doesn’t block the main queue.
    // >
    // > – https://developer.apple.com/documentation/avfoundation/capture_setup/avcam_building_a_camera_app
    private let sessionQueue = DispatchQueue(label: "qrlogincamerasession.queue.serial")
    // Keep Vision results in frame order and avoid performing the same request concurrently.
    private let detectionQueue = DispatchQueue(label: "codescanner.detection.queue.serial")
    // The preview layer retains the session, so it cannot be transferred into a Mutex.
    // Configure it before startup, then serialize startup and camera changes on sessionQueue.
    nonisolated private let session = OSAllocatedUnfairLock(uncheckedState: AVCaptureSession())
    nonisolated private let requests = Mutex<[VNRequest]>([])
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var cancellables = Set<AnyCancellable>()

    nonisolated private let sampler = ScannerFrameSampler()
    private var detection: UUID?
    private var isVisible = false

    private var canDeliverResult: Bool {
        guard let detection, isVisible, sampler.isCurrent(detection) else { return false }
        return session.withLockIfAvailableUnchecked { $0.isRunning } == true
    }

    private let instructionText: String
    private let format: ScannedCodeFormat
    private let showsBuiltInCancelButton: Bool

    /// - Parameter showsBuiltInCancelButton: When `false`, the controller's own
    ///   cancel button is hidden — for callers that embed the scanner and draw
    ///   their own dismissal control (e.g. the QR-login scanner).
    init(instructionText: String, format: ScannedCodeFormat, showsBuiltInCancelButton: Bool = true) {
        self.instructionText = instructionText
        self.format = format
        self.showsBuiltInCancelButton = showsBuiltInCancelButton
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        configureMainView()
        configureDimmingViews()
        configureScanAreaView()
        configureInstructionLabel()

        configureBarcodeDetection()

        configureCancelButton()
        configureSwapCameraButton()

        startLiveVideo()
    }

    private func configureCancelButton() {
        cancelButton.isHidden = !showsBuiltInCancelButton
        cancelButton.setTitle(Localization.cancel, for: .normal)
        cancelButton.tintColor = UIColor.white
        cancelButton.addTarget(self, action: #selector(cancelButtonTapped), for: .touchUpInside)
    }

    private func configureSwapCameraButton() {
        let isFrontCameraAvailable = captureDevice(with: .front) != nil
        let isBackCameraAvailable = captureDevice(with: .back) != nil
        swapCameraButton.isHidden = !(isFrontCameraAvailable && isBackCameraAvailable)
        swapCameraButton.tintColor = UIColor.white
        swapCameraButton.addTarget(self, action: #selector(swapCamera), for: .touchUpInside)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sampler.reset()
        isVisible = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        sampler.reset(paused: true)
    }

    @objc func cancelButtonTapped() {
        isVisible = false
        sampler.reset(paused: true)
        dismiss(animated: true)
    }

    /// The scan area shrinks when the accessory needs more height than the dimmed area has.
    func addBottomAccessoryView(_ accessoryView: UIView) {
        loadViewIfNeeded()
        accessoryView.translatesAutoresizingMaskIntoConstraints = false
        accessoryView.setContentCompressionResistancePriority(Constants.bottomAccessoryPriorityAboveScanAreaHeight, for: .vertical)
        // Below the scan area centering, so the accessory stretches to keep the scan area centered when there is room.
        accessoryView.setContentHuggingPriority(Constants.bottomAccessoryHuggingPriority, for: .vertical)
        bottomDimmingView.addSubview(accessoryView)
        // A landscape iPhone has no room below a centered 200pt scan area for the instruction and the accessory.
        // Like on Android, the top dimmed area gives way first, then the scan area.
        instructionLabel.setContentCompressionResistancePriority(Constants.bottomAccessoryPriorityAboveScanAreaHeight, for: .vertical)
        scanAreaView.constraints
            .filter { $0.firstAttribute == .height && $0.relation == .greaterThanOrEqual }
            .forEach { $0.priority = Constants.scanAreaMinimumHeightPriorityWithBottomAccessory }
        view.constraints
            .filter { $0.firstItem === scanAreaView && $0.firstAttribute == .centerY }
            .forEach { $0.priority = .defaultLow }
        // The top dimmed area is held open by its buttons, so they must not be squeezed in its place.
        [cancelButton, swapCameraButton].forEach { $0?.setContentCompressionResistancePriority(.required, for: .vertical) }
        let bottomToSafeArea = accessoryView.bottomAnchor.constraint(equalTo: bottomDimmingView.safeAreaLayoutGuide.bottomAnchor)
        bottomToSafeArea.priority = .defaultHigh
        NSLayoutConstraint.activate([
            topDimmingView.bottomAnchor.constraint(greaterThanOrEqualTo: cancelButton.bottomAnchor, constant: Constants.topButtonsBottomInset),
            topDimmingView.bottomAnchor.constraint(greaterThanOrEqualTo: swapCameraButton.bottomAnchor, constant: Constants.topButtonsBottomInset),
            accessoryView.topAnchor.constraint(equalTo: bottomDimmingView.topAnchor),
            accessoryView.leadingAnchor.constraint(equalTo: bottomDimmingView.safeAreaLayoutGuide.leadingAnchor),
            accessoryView.trailingAnchor.constraint(equalTo: bottomDimmingView.safeAreaLayoutGuide.trailingAnchor),
            accessoryView.bottomAnchor.constraint(lessThanOrEqualTo: bottomDimmingView.bottomAnchor,
                                                  constant: -Constants.bottomAccessoryMinimumBottomInset),
            bottomToSafeArea
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        updatePreviewLayerOrientation()
        previewLayer?.frame = videoOutputImageView.bounds
    }
}

extension CodeScannerViewController: AVCaptureVideoDataOutputSampleBufferDelegate {
    /// Performs Vision request from live video stream.
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        let cameraData = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil) as? Data

        sampler.sample { [weak self] generation in
            // Access of view frame is required on the main thread.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isVisible, self.detection == nil, self.sampler.isCurrent(generation) else { return }

                let orientation = self.imageOrientationFromDeviceOrientation()
                let ciImage = self.imageForBarcodeDetection(from: image, orientation: orientation)

                // Drop sampled frames until the current request finishes instead of retaining a backlog.
                self.detection = generation
                self.detectionQueue.async { [weak self] in
                    guard let self else { return }
                    defer {
                        DispatchQueue.main.async { [weak self] in
                            self?.detection = nil
                        }
                    }

                    do {
                        try self.requests.withLock { requests in
                            let options: [VNImageOption: Any] = cameraData.map { [.cameraIntrinsics: $0] } ?? [:]
                            let handler = VNImageRequestHandler(ciImage: ciImage, orientation: orientation, options: options)
                            try handler.perform(requests)
                        }
                    } catch {
                        DDLogError("Error performing barcode detection request: \(error)")
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.canDeliverResult else { return }
                            if case let .barcode(completion) = self.format {
                                // Already on main; the helper schedules another hop, so deliver directly here.
                                completion(.failure(error))
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Video Processing
//
private extension CodeScannerViewController {
    func imageForBarcodeDetection(from image: CIImage, orientation: CGImagePropertyOrientation) -> CIImage {
        let ciImage = image.oriented(orientation)

        // Calculates the scan area frame after scaling to the video image size.
        let imageExtent = ciImage.extent
        let scanAreaRect = scanAreaView.frame
        let scaledScanAreaRect = BarcodeScannerFrameScaler.scaling(scanAreaRect, in: videoOutputImageView.frame, to: imageExtent)

        // Crops scan area from the original video output image.
        let croppedCIImage = ciImage.cropped(to: scaledScanAreaRect)
        return croppedCIImage
    }
}

// MARK: Video Setup
//
private extension CodeScannerViewController {
    /// Enables and starts live stream video, if available.
    func startLiveVideo() {
        session.withLockUnchecked { configureSession($0) }
    }

    func configureSession(_ session: AVCaptureSession) {
        session.sessionPreset = .photo
        if session.isMultitaskingCameraAccessSupported {
            session.isMultitaskingCameraAccessEnabled = true
        }

        guard let captureDevice = AVCaptureDevice.default(for: .video),
            let deviceInput = try? AVCaptureDeviceInput(device: captureDevice) else {
                return
        }

        let deviceOutput = AVCaptureVideoDataOutput()
        deviceOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        // Sets the quality of the video.
        deviceOutput.setSampleBufferDelegate(self, queue: sampler.queue)
        // What the camera is seeing.
        session.addInput(deviceInput)
        // What we will display on the screen.
        session.addOutput(deviceOutput)

        // Shows the video as it's being captured.
        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        self.previewLayer = previewLayer

        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.frame = videoOutputImageView.bounds
        videoOutputImageView.layer.addSublayer(previewLayer)
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: captureDevice, previewLayer: previewLayer)

        rotationCoordinator?.publisher(for: \.videoRotationAngleForHorizonLevelPreview)
            .sink { [weak self] angle in
                guard let self,
                      let connection = self.previewLayer?.connection else { return }
                connection.videoRotationAngle = angle
            }
            .store(in: &cancellables)

        sessionQueue.async { [weak self] in
            self?.session.withLockUnchecked { $0.startRunning() }
        }
    }
}

// MARK: Barcode Detection
//
private extension CodeScannerViewController {
    func configureBarcodeDetection() {
        requests.withLock { requests in
            switch format {
            case .barcode:
                let barcodeRequest = VNDetectBarcodesRequest { @Sendable [weak self] request, error in
                    self?.handleBarcodeDetectionResults(request: request, error: error)
                }
                requests = [barcodeRequest]
            case let .text(recognitionLevel, _):
                let textRequest = VNRecognizeTextRequest { @Sendable [weak self] request, error in
                    self?.handleTextDetectionResults(request: request, error: error)
                }
                if let recognitionLevel {
                    textRequest.recognitionLevel = recognitionLevel
                }
                requests = [textRequest]
            }
        }
    }

    nonisolated func handleBarcodeDetectionResults(request: VNRequest, error: Error?) {
        if let error {
            deliverBarcodeDetectionResult(.failure(error))
            return
        }
        let barcodeObservations = request.results?.compactMap { $0 as? VNBarcodeObservation } ?? []

        let barcodes: [ScannedBarcode] = barcodeObservations.compactMap {
            guard let payloadStringValue = $0.payloadStringValue else {
                return nil
            }

            return ScannedBarcode(payloadStringValue: payloadStringValue, symbology: $0.symbology)
        }.uniqued()

        deliverBarcodeDetectionResult(.success(barcodes))
    }

    nonisolated func deliverBarcodeDetectionResult(_ result: Result<[ScannedBarcode], Error>) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.canDeliverResult else { return }
            guard case let .barcode(completion) = self.format else { return }
            // Empty frames and errors must reach consumers to interrupt consecutive detection streaks.
            completion(result)
        }
    }

    nonisolated func handleTextDetectionResults(request: VNRequest, error: Error?) {
        guard let textObservations = request.results?.compactMap({ $0 as? VNRecognizedTextObservation }) else {
            return
        }

        let recognizedStrings = textObservations.compactMap { observation in
            // Returns the string of the top `VNRecognizedText` instance.
            observation.topCandidates(1).first?.string
        }.uniqued()

        DispatchQueue.main.async { [weak self] in
            guard let self, self.canDeliverResult, recognizedStrings.isNotEmpty else { return }
            guard case let .text(_, completion) = self.format else { return }
            completion(.success(recognizedStrings))
        }
    }
}

// MARK: Configurations
//
private extension CodeScannerViewController {
    func configureMainView() {
        view.backgroundColor = .basicBackground
    }

    func configureScanAreaView() {
        scanAreaView.backgroundColor = .clear
    }

    func configureDimmingViews() {
        [topDimmingView, bottomDimmingView].forEach { configureDimmingView($0) }
    }

    func configureDimmingView(_ view: UIView) {
        view.backgroundColor = Constants.dimmingColor
    }

    func configureInstructionLabel() {
        instructionLabel.backgroundColor = Constants.dimmingColor
        instructionLabel.textAlignment = .center
        instructionLabel.applyHeadlineStyle()
        instructionLabel.textColor = .white
        instructionLabel.textInsets = Constants.instructionTextInsets
        instructionLabel.text = instructionText
        instructionLabel.numberOfLines = 0
    }
}

// MARK: Orientation Handling
//
private extension CodeScannerViewController {
    enum VideoRotationAngle {
        static let portrait: CGFloat = 90
        static let landscapeRight: CGFloat = 0
        static let landscapeLeft: CGFloat = 180
        static let portraitUpsideDown: CGFloat = 270
    }

    func updatePreviewLayerOrientation() {
        if let connection = previewLayer?.connection {
            let orientation = view.window?.windowScene?.interfaceOrientation
            let videoRotationAngle: CGFloat
            switch orientation {
            case .portrait:
                videoRotationAngle = VideoRotationAngle.portrait
            case .landscapeRight:
                videoRotationAngle = VideoRotationAngle.landscapeRight
            case .landscapeLeft:
                videoRotationAngle = VideoRotationAngle.landscapeLeft
            case .portraitUpsideDown:
                videoRotationAngle = VideoRotationAngle.portraitUpsideDown
            default:
                videoRotationAngle = VideoRotationAngle.portrait
            }
            updatePreviewLayerVideoRotationAngle(connection: connection, angle: videoRotationAngle)
        }
    }

    func updatePreviewLayerVideoRotationAngle(connection: AVCaptureConnection, angle: CGFloat) {
        connection.videoRotationAngle = angle
    }
}

private extension CodeScannerViewController {
    func imageOrientationFromDeviceOrientation() -> CGImagePropertyOrientation {
        let orientation = UIDevice.current.orientation
        let imageOrientation: CGImagePropertyOrientation
        switch orientation {
        case .portrait:
            imageOrientation = .right
        case .portraitUpsideDown:
            imageOrientation = .left
        case .landscapeLeft:
            imageOrientation = .up
        case .landscapeRight:
            imageOrientation = .down
        case .unknown:
            DDLogWarn("The device orientation is unknown, barcode detection may be affected.")
            fallthrough
        default:
            imageOrientation = .right
        }
        return imageOrientation
    }
}

private extension CodeScannerViewController {
    enum Constants {
        static let dimmingColor = UIColor(white: 0.0, alpha: 0.5)
        static let instructionTextInsets = UIEdgeInsets(top: 11, left: 0, bottom: 11, right: 0)
        /// An iPad form sheet has no bottom safe area, so without this the accessory sits on its rounded bottom corners.
        static let bottomAccessoryMinimumBottomInset: CGFloat = 8
        static let bottomAccessoryPriorityAboveScanAreaHeight = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue + 1)
        /// Matches the buttons' top inset in the XIB.
        static let topButtonsBottomInset: CGFloat = 20
        static let bottomAccessoryHuggingPriority = UILayoutPriority(UILayoutPriority.defaultLow.rawValue - 1)
        static let scanAreaMinimumHeightPriorityWithBottomAccessory = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)
    }

    enum Localization {
        static let cancel = NSLocalizedString("Cancel", comment: "Button to dismiss the screen")
    }
}

private extension CodeScannerViewController {
    @objc func swapCamera() {
        guard sampler.isActive else { return }
        sampler.reset(paused: true)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.withLockUnchecked { self.switchInput(in: $0) }
            self.sampler.queue.async { [weak self] in self?.sampler.reset() }
        }
    }

    nonisolated func switchInput(in session: AVCaptureSession) {
        // Get current input
        guard let input = session.inputs.first as? AVCaptureDeviceInput else { return }

        // Begin new session configuration and defer commit
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Create new capture device
        var newDevice: AVCaptureDevice?
        if input.device.position == .back {
            newDevice = captureDevice(with: .front)
        } else {
            newDevice = captureDevice(with: .back)
        }

        // Ensure newDevice is not nil
        guard let validDevice = newDevice else {
            DDLogError("Failed to find a new camera device.")
            return
        }

        // Create new capture input
        var deviceInput: AVCaptureDeviceInput!
        do {
            deviceInput = try AVCaptureDeviceInput(device: validDevice)
        } catch {
            DDLogError("Error creating device input: \(error)")
            return
        }

        // Swap capture device inputs
        session.removeInput(input)
        session.addInput(deviceInput)
    }

    /// Create new capture device with requested position
    nonisolated func captureDevice(with position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes:
                                                        [
                                                            .builtInWideAngleCamera,
                                                            .builtInDualCamera,
                                                            .builtInTelephotoCamera
                                                        ],
                                                       mediaType: AVMediaType.video,
                                                       position: .unspecified).devices

        for device in devices {
            if device.position == position {
                return device
            }
        }

        return nil
    }
}

// Capture and delayed work use the same serial queue. A reset also invalidates frames already sent to Vision.
final class ScannerFrameSampler: Sendable {
    private struct State {
        var generation: UUID? = UUID()
        var lastRun = Date.distantPast
        var pending: DispatchWorkItem?
    }

    let queue = DispatchQueue(label: "codescanner.frames")
    private let state = Mutex(State())

    var isActive: Bool { state.withLock { $0.generation != nil } }

    func isCurrent(_ generation: UUID) -> Bool {
        state.withLock { $0.generation == generation }
    }

    func reset(paused: Bool = false) {
        state.withLock { state in
            state.pending?.cancel()
            state = State(generation: paused ? nil : UUID())
        }
    }

    func sample(_ process: @escaping @Sendable (UUID) -> Void) {
        state.withLock { state in
            guard let generation = state.generation else { return }
            state.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.state.withLock({ state in
                    guard state.generation == generation else { return false }
                    state.lastRun = Date()
                    state.pending = nil
                    return true
                }) else { return }
                process(generation)
            }
            state.pending = work
            let delay = Date().timeIntervalSince(state.lastRun) > 0.1 ? 0.0 : 0.1
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }
}
