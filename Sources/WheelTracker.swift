import AVFoundation
import CoreGraphics
import Foundation
import Vision

enum SteerMode: String {
    case auto = "AUTO"
    case twoHand = "2-HAND"
    case oneHand = "1-HAND"
}

enum DriveStatus: String {
    case noHands = "NO HANDS"
    case straight = "STRAIGHT"
    case left = "LEFT ◄"
    case right = "► RIGHT"
    case brake = "BRAKE"
    case boost = "BOOST!"
}

struct WheelSnapshot {
    let angleDegrees: Double       // filtered steering angle (-60 .. +60), negative = LEFT, positive = RIGHT
    let rawAngleDegrees: Double
    let handsDetected: Int
    let leftPalm: CGPoint?         // mirrored normalized 0..1 bottom-left
    let rightPalm: CGPoint?
    let wheelCenter: CGPoint       // mirrored normalized 0..1 bottom-left
    let status: DriveStatus
    let steerLeft: Bool
    let steerRight: Bool
    let gasDown: Bool
    let brakeDown: Bool
    let boostDown: Bool
    let fps: Double
}

protocol WheelTrackerDelegate: AnyObject {
    func wheelTracker(_ tracker: WheelTracker, didUpdate snapshot: WheelSnapshot)
    func wheelTracker(_ tracker: WheelTracker, cameraStatusChanged authorized: Bool)
}

final class WheelTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    weak var delegate: WheelTrackerDelegate?

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.local.airwheel.session", qos: .userInteractive)
    private let visionQueue = DispatchQueue(label: "com.local.airwheel.vision", qos: .userInteractive)

    private let handRequest: VNDetectHumanHandPoseRequest = {
        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 2
        return req
    }()

    private var videoInput: AVCaptureDeviceInput?
    private let videoOutput = AVCaptureVideoDataOutput()

    // Anti-wobble double filter
    private var median = Median3Filter()
    private let angleFilter = OneEuroAngleFilter(minCutoff: 0.85, beta: 0.018, dCutoff: 1.0)
    private var lastValidAngle: Double = 0.0
    private var lastCenter: CGPoint = CGPoint(x: 0.5, y: 0.48)
    private var missedFrames = 0

    // Hysteresis steering state (eliminates key chatter around deadzone edge!)
    private var isTurningLeft = false
    private var isTurningRight = false

    // Tunable user controls
    var steerMode: SteerMode = .auto
    var deadzoneDegrees: Double = 9.0       // 4 .. 22 deg
    var stabilityLevel: Double = 0.65       // 0 (snappy) .. 1 (ultra steady)
    var zeroOffsetDegrees: Double = 0.0
    var autoGas: Bool = true
    var brakeOnFist: Bool = true
    var boostOnPinch: Bool = false          // off by default so zero accidental boosts

    var availableDevices: [AVCaptureDevice] = []
    private(set) var currentDeviceID: String?

    private var lastFrameTime: Double = CACurrentMediaTime()
    private var smoothedFPS: Double = 30.0

    override init() {
        super.init()
        refreshDevices()
    }

    func refreshDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        availableDevices = discovery.devices
    }

    func start(deviceID: String? = nil) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun(deviceID: deviceID)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.configureAndRun(deviceID: deviceID)
                } else {
                    DispatchQueue.main.async {
                        self.delegate?.wheelTracker(self, cameraStatusChanged: false)
                    }
                }
            }
        default:
            DispatchQueue.main.async {
                self.delegate?.wheelTracker(self, cameraStatusChanged: false)
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func switchDevice(to deviceID: String) {
        configureAndRun(deviceID: deviceID)
    }

    func calibrateZero() {
        zeroOffsetDegrees = lastValidAngle + zeroOffsetDegrees
        isTurningLeft = false
        isTurningRight = false
    }

    func resetZero() {
        zeroOffsetDegrees = 0.0
    }

    private func updateFilterParams() {
        // Map stabilityLevel (0 = snappy, 1 = rock-solid) to One-Euro cutoff/beta
        let s = max(0.0, min(1.0, stabilityLevel))
        angleFilter.minCutoff = 1.6 - s * 1.15   // 1.60 .. 0.45
        angleFilter.beta = 0.032 - s * 0.022     // 0.032 .. 0.010
    }

    private func configureAndRun(deviceID: String?) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.refreshDevices()
            let target = self.availableDevices.first(where: { $0.uniqueID == deviceID })
                ?? self.availableDevices.first(where: { $0.deviceType == .builtInWideAngleCamera })
                ?? self.availableDevices.first(where: { $0.position == .front })
                ?? self.availableDevices.first

            guard let device = target else {
                DispatchQueue.main.async {
                    self.delegate?.wheelTracker(self, cameraStatusChanged: false)
                }
                return
            }

            self.session.beginConfiguration()
            if self.session.canSetSessionPreset(.vga640x480) {
                self.session.sessionPreset = .vga640x480
            }

            if let existing = self.videoInput {
                self.session.removeInput(existing)
                self.videoInput = nil
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.videoInput = input
                    self.currentDeviceID = device.uniqueID
                }
            } catch {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    self.delegate?.wheelTracker(self, cameraStatusChanged: false)
                }
                return
            }

            if !self.session.outputs.contains(self.videoOutput) {
                self.videoOutput.alwaysDiscardsLateVideoFrames = true
                self.videoOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                self.videoOutput.setSampleBufferDelegate(self, queue: self.visionQueue)
                if self.session.canAddOutput(self.videoOutput) {
                    self.session.addOutput(self.videoOutput)
                }
            }

            self.session.commitConfiguration()
            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async {
                self.delegate?.wheelTracker(self, cameraStatusChanged: true)
            }
        }
    }

    // MARK: - Frame Processing

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        let dt = max(0.001, now - lastFrameTime)
        lastFrameTime = now
        smoothedFPS = smoothedFPS * 0.88 + min(120.0, 1.0 / dt) * 0.12

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([handRequest])
        } catch {
            return
        }

        let observations = handRequest.results ?? []
        guard !observations.isEmpty else {
            missedFrames += 1
            if missedFrames <= 6 {
                // Brief dropout hold so steering doesn't violently snap straight mid-corner!
                let snap = WheelSnapshot(
                    angleDegrees: lastValidAngle,
                    rawAngleDegrees: lastValidAngle,
                    handsDetected: 0,
                    leftPalm: nil,
                    rightPalm: nil,
                    wheelCenter: lastCenter,
                    status: isTurningLeft ? .left : (isTurningRight ? .right : .straight),
                    steerLeft: isTurningLeft,
                    steerRight: isTurningRight,
                    gasDown: autoGas,
                    brakeDown: false,
                    boostDown: false,
                    fps: smoothedFPS
                )
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.delegate?.wheelTracker(self, didUpdate: snap)
                }
                return
            }

            // Hands truly gone -> safely release all keys!
            isTurningLeft = false
            isTurningRight = false
            median.reset()
            angleFilter.reset()
            let snap = WheelSnapshot(
                angleDegrees: 0,
                rawAngleDegrees: 0,
                handsDetected: 0,
                leftPalm: nil,
                rightPalm: nil,
                wheelCenter: lastCenter,
                status: .noHands,
                steerLeft: false,
                steerRight: false,
                gasDown: false,
                brakeDown: false,
                boostDown: false,
                fps: smoothedFPS
            )
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.delegate?.wheelTracker(self, didUpdate: snap)
            }
            return
        }

        missedFrames = 0
        updateFilterParams()

        // Extract rock-solid palm centers (average of wrist + middleMCP + indexMCP)
        struct HandInfo {
            let palm: CGPoint
            let isFist: Bool
            let isPinching: Bool
        }

        var hands: [HandInfo] = []
        for obs in observations {
            guard let pts = try? obs.recognizedPoints(.all) else { continue }
            func mp(_ j: VNHumanHandPoseObservation.JointName) -> CGPoint? {
                guard let p = pts[j], p.confidence > 0.2 else { return nil }
                return CGPoint(x: 1.0 - p.location.x, y: p.location.y) // mirrored
            }
            guard let wrist = mp(.wrist) else { continue }
            let mMCP = mp(.middleMCP) ?? wrist
            let iMCP = mp(.indexMCP) ?? mMCP
            let palm = CGPoint(
                x: (wrist.x + mMCP.x + iMCP.x) / 3.0,
                y: (wrist.y + mMCP.y + iMCP.y) / 3.0
            )
            let scale = max(0.07, hypot(mMCP.x - wrist.x, mMCP.y - wrist.y))

            // Fist detection (all 4 fingertips close to wrist)
            var curledCount = 0
            let checks: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] = [
                (.indexTip, .indexPIP), (.middleTip, .middlePIP),
                (.ringTip, .ringPIP), (.littleTip, .littlePIP),
            ]
            for (tipJ, pipJ) in checks {
                if let tip = mp(tipJ), let pip = mp(pipJ) {
                    if hypot(tip.x - wrist.x, tip.y - wrist.y) < hypot(pip.x - wrist.x, pip.y - wrist.y) * 1.05 {
                        curledCount += 1
                    }
                }
            }
            let isFist = curledCount >= 3

            var isPinching = false
            if let th = mp(.thumbTip), let idx = mp(.indexTip) {
                isPinching = (hypot(th.x - idx.x, th.y - idx.y) / scale) < 0.30
            }
            hands.append(HandInfo(palm: palm, isFist: isFist, isPinching: isPinching))
        }

        hands.sort { $0.palm.x < $1.palm.x }
        guard !hands.isEmpty else { return }

        var rawAngle: Double = 0.0
        var leftPalm: CGPoint?
        var rightPalm: CGPoint?
        var center = lastCenter

        let useTwoHands = (steerMode == .twoHand && hands.count >= 2) || (steerMode == .auto && hands.count >= 2)
        if useTwoHands {
            let lh = hands.first!
            let rh = hands.last!
            leftPalm = lh.palm
            rightPalm = rh.palm
            center = CGPoint(x: (lh.palm.x + rh.palm.x) * 0.5, y: (lh.palm.y + rh.palm.y) * 0.5)
            // Classic steering wheel angle: right hand lower = turning RIGHT (+deg)
            let dx = Double(rh.palm.x - lh.palm.x)
            let dy = Double(lh.palm.y - rh.palm.y) // flipped so clockwise turn = +deg (RIGHT)
            if abs(dx) > 0.05 {
                rawAngle = atan2(dy, dx) * 180.0 / Double.pi
            } else {
                rawAngle = lastValidAngle
            }
        } else if steerMode == .twoHand && hands.count < 2 {
            // Waiting for second hand — stay straight safely
            rawAngle = 0.0
            leftPalm = hands.first?.palm
            center = hands.first?.palm ?? lastCenter
        } else {
            // 1-Hand steering: horizontal offset from center (0.5)
            let h = hands.first!
            leftPalm = h.palm
            center = CGPoint(x: 0.5, y: h.palm.y)
            rawAngle = Double(h.palm.x - 0.5) * 165.0
        }

        let clampedRaw = max(-65.0, min(65.0, rawAngle - zeroOffsetDegrees))
        let spikedFree = median.push(clampedRaw)
        let smoothed = angleFilter.filter(value: spikedFree, timestamp: now)
        lastValidAngle = smoothed
        lastCenter = center

        // Deadzone + Hysteresis (zero flicker/chatter on straight roads!)
        let enterDZ = max(4.0, min(22.0, deadzoneDegrees))
        let exitDZ = max(2.0, enterDZ - 3.0)

        if !isTurningLeft && smoothed < -enterDZ {
            isTurningLeft = true
            isTurningRight = false
        } else if isTurningLeft && smoothed > -exitDZ {
            isTurningLeft = false
        }

        if !isTurningRight && smoothed > enterDZ {
            isTurningRight = true
            isTurningLeft = false
        } else if isTurningRight && smoothed < exitDZ {
            isTurningRight = false
        }

        let brakeDown = brakeOnFist && (
            (hands.count >= 2 && hands.allSatisfy { $0.isFist }) ||
            (hands.count == 1 && hands[0].isFist)
        )
        let boostDown = boostOnPinch && hands.contains { $0.isPinching } && !brakeDown
        let gasDown = autoGas && !brakeDown

        let status: DriveStatus
        if brakeDown {
            status = .brake
        } else if boostDown {
            status = .boost
        } else if isTurningLeft {
            status = .left
        } else if isTurningRight {
            status = .right
        } else {
            status = .straight
        }

        let snap = WheelSnapshot(
            angleDegrees: smoothed,
            rawAngleDegrees: clampedRaw,
            handsDetected: hands.count,
            leftPalm: leftPalm,
            rightPalm: rightPalm,
            wheelCenter: center,
            status: status,
            steerLeft: isTurningLeft,
            steerRight: isTurningRight,
            gasDown: gasDown,
            brakeDown: brakeDown,
            boostDown: boostDown,
            fps: smoothedFPS
        )

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.wheelTracker(self, didUpdate: snap)
        }
    }
}
