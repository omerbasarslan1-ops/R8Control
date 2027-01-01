import XCTest
@testable import R8Core

final class R8FeatureTests: XCTestCase {
    // MARK: - GyroLogFormatter

    func testGyroHeaderAndMonotonicSamples() {
        var formatter = GyroLogFormatter(orientation: .hotShoeUpright)
        let header = formatter.makeHeader(
            videoFileName: "MVI_0123.MP4",
            recordedAt: Date(timeIntervalSince1970: 1_798_828_200),
            movieDigitalISEnabled: true
        )
        XCTAssertTrue(header.contains("GYROFLOW IMU LOG"))
        XCTAssertTrue(header.contains("tscale,0.000001"))
        XCTAssertTrue(header.contains("gscale,0.0001"))
        XCTAssertTrue(header.contains("orientation,XYZ"))
        XCTAssertTrue(header.contains("t,gx,gy,gz"))
        XCTAssertTrue(header.contains("Movie Digital IS enabled"))

        XCTAssertEqual(formatter.formatSample(GyroSample(timestamp: 10.0, gx: 0.1, gy: -0.2, gz: 0.0)), "0,1000,-2000,0\n")
        XCTAssertNil(formatter.formatSample(GyroSample(timestamp: 10.0, gx: 0.1, gy: 0.0, gz: 0.0)))
        XCTAssertNil(formatter.formatSample(GyroSample(timestamp: 9.99, gx: 0.1, gy: 0.0, gz: 0.0)))
        XCTAssertNil(formatter.formatSample(GyroSample(timestamp: 10.01, gx: Double.nan, gy: 0.0, gz: 0.0)))
        XCTAssertEqual(formatter.formatSample(GyroSample(timestamp: 10.005, gx: 0.0, gy: 0.0, gz: 1.0)), "5000,0,0,10000\n")
    }

    func testGyroSidecarMatching() {
        XCTAssertEqual(GyroLogFormatter.sidecarFileName(for: "MVI_0123.MP4"), "MVI_0123.gcsv")
        XCTAssertEqual(GyroLogFormatter.sidecarFileName(for: "/DCIM/100CANON/MVI_0123.MOV"), "MVI_0123.gcsv")
        XCTAssertEqual(GyroLogFormatter.sidecarFileName(for: "clip.v2.mp4"), "clip.v2.gcsv")
        XCTAssertNil(GyroLogFormatter.sidecarFileName(for: "   "))
    }

    // MARK: - ImageQualityCodec

    func testImageQualityCodecSafetyGates() {
        let forbidden = ImageQualityCodec.decodeDescriptor(
            propertyCode: 0xD11B,
            currentRaw: 0x0001,
            allowedRaw: [0x0001],
            isVerifiedFromHardware: true
        )
        XCTAssertEqual(forbidden, .failure(.forbiddenPropertyCode(0xD11B)))

        let forbiddenBC = ImageQualityCodec.decodeDescriptor(
            propertyCode: 0xD1BC,
            currentRaw: 0x0001,
            allowedRaw: [0x0001],
            isVerifiedFromHardware: true
        )
        XCTAssertEqual(forbiddenBC, .failure(.forbiddenPropertyCode(0xD1BC)))

        let decodedResult = ImageQualityCodec.decodeDescriptorBytes(
            currentBytes: [0x34, 0x12],
            allowedBytes: [0x34, 0x12, 0x78, 0x56],
            isVerifiedFromHardware: true
        )
        guard case .success(let desc) = decodedResult else {
            return XCTFail("Expected valid descriptor decode")
        }
        XCTAssertEqual(desc.current.rawValue, 0x1234)
        XCTAssertEqual(desc.orderedAllowedValues.count, 2)

        // Default allowRemoteWrite == false
        XCTAssertEqual(
            ImageQualityCodec.encodeWrite(target: ImageQualityValue(rawValue: 0x5678), descriptor: desc),
            .failure(.remoteWriteDisabled)
        )
        XCTAssertEqual(
            ImageQualityCodec.encodeWrite(target: ImageQualityValue(rawValue: 0x9999), descriptor: desc, allowRemoteWrite: true),
            .failure(.valueNotInAllowlist(0x9999))
        )

        let allowedWrite = ImageQualityCodec.encodeWrite(
            target: ImageQualityValue(rawValue: 0x5678),
            descriptor: desc,
            allowRemoteWrite: true
        )
        XCTAssertEqual(
            allowedWrite,
            .success(
                EncodedImageQualityWrite(
                    propertyCode: 0xD120,
                    value: ImageQualityValue(rawValue: 0x5678),
                    littleEndianPayload: [0x78, 0x56]
                )
            )
        )
        XCTAssertEqual(ImageQualityCodec.displayLabel(for: desc.current, verifiedMap: [:]), "Unverified (0x1234)")
    }

    // MARK: - LiveViewOptimizer

    func testLiveViewOptimizerHandles76msBottleneckAndLowMemory() {
        let optimizer = LiveViewOptimizer(profile: .iPadMini2)
        XCTAssertEqual(optimizer.targetFPS, .balanced)

        var decision = optimizer.currentDecision()
        for _ in 0..<3 {
            decision = optimizer.recordFrameProcessing(durationMs: 76.0)
        }
        XCTAssertEqual(decision.targetFPS, .fallback)
        XCTAssertEqual(decision.downscaleFactor, 0.5)
        XCTAssertEqual(decision.maxDecodedWidth(baseWidth: 1920), 960)

        let critical = optimizer.recordFrameProcessing(durationMs: 12.0, memoryPressure: .critical)
        XCTAssertEqual(critical.targetFPS, .fallback)
        XCTAssertEqual(critical.downscaleFactor, 0.35)
    }

    func testLiveViewOptimizerUpgradesAfterHysteresis() {
        let optimizer = LiveViewOptimizer(profile: .standard)
        var decision = optimizer.currentDecision()
        for _ in 0..<25 {
            decision = optimizer.recordFrameProcessing(durationMs: 10.0)
        }
        XCTAssertEqual(decision.targetFPS, .high)
        XCTAssertEqual(decision.downscaleFactor, 1.0)
        XCTAssertFalse(optimizer.shouldProcessNextFrame(now: 1.01, lastProcessedAt: 1.0, isDecodeInFlight: false))
        XCTAssertTrue(optimizer.shouldProcessNextFrame(now: 1.03, lastProcessedAt: 1.0, isDecodeInFlight: false))
    }

    func testLiveViewOptimizerCapsImmediatelyOnMemoryWarning() {
        let optimizer = LiveViewOptimizer(profile: .standard)
        for _ in 0..<25 {
            optimizer.recordFrameProcessing(durationMs: 10.0)
        }
        XCTAssertEqual(optimizer.targetFPS, .high)
        let warned = optimizer.recordFrameProcessing(durationMs: 10.0, memoryPressure: .warning)
        XCTAssertEqual(warned.targetFPS, .balanced)
        XCTAssertEqual(warned.downscaleFactor, 0.75)
    }

    // MARK: - ExportGuard

    func testExportGuardBlocksRecordingAndRestoresLiveView() {
        var guardSM = ExportGuard()
        guardSM.recordingStarted(activeClipName: "MVI_0123.MP4")

        switch guardSM.canExport(clipName: "MVI_0123.MP4") {
        case .failure(.activeClipUnfinished("MVI_0123.MP4")):
            break
        default:
            XCTFail("Expected activeClipUnfinished for MVI_0123.MP4")
        }
        switch guardSM.canExport(clipName: "MVI_0122.MP4") {
        case .failure(.cameraRecordingInProgress):
            break
        default:
            XCTFail("Expected cameraRecordingInProgress for MVI_0122.MP4")
        }

        guardSM.recordingStopped()
        guard case .success(let poll) = guardSM.beginExport(clipName: "MVI_0123.MP4") else {
            return XCTFail("Expected export to start after recording stops")
        }
        XCTAssertEqual(poll.pollingHz, 8)
        XCTAssertTrue(guardSM.isLiveViewSuspended)

        XCTAssertEqual(guardSM.markAwaitingCompletion(), .success(ExportGuardPollConfig(pollingHz: 8)))
        if case .failure(let error) = guardSM.finishExport() {
            return XCTFail("Expected finishExport success, got \(error)")
        }
        XCTAssertEqual(guardSM.state, .restoringLiveView)
        XCTAssertEqual(guardSM.currentPollingConfig.pollingHz, 0)

        if case .failure(let error) = guardSM.liveViewResumed() {
            return XCTFail("Expected liveViewResumed success, got \(error)")
        }
        XCTAssertEqual(guardSM.state, .idle)
        XCTAssertFalse(guardSM.isLiveViewSuspended)
    }

    // MARK: - ERR70LogBuffer

    func testERR70LogBufferRingWrapAndReport() {
        let buffer = ERR70LogBuffer(capacity: 3)
        let baseDate = Date(timeIntervalSince1970: 1_798_828_200)
        buffer.recordPTPCommand(opCode: 0x1002, detail: "OpenSession", timestamp: baseDate)
        buffer.recordPTPCommand(opCode: 0x9116, detail: "LV Poll", timestamp: baseDate.addingTimeInterval(1))
        buffer.append(category: .state, message: "REC ON", timestamp: baseDate.addingTimeInterval(2))
        buffer.recordError("ERR70 detected", code: 70, timestamp: baseDate.addingTimeInterval(3))

        let entries = buffer.snapshot()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.map { $0.sequence }, [2, 3, 4])

        let report = buffer.formatReport(trigger: "ERR70", appVersion: "hud-mode", commit: "b3e560a", generatedAt: baseDate)
        XCTAssertTrue(report.contains("Entries: 3/3"))
        XCTAssertTrue(report.contains("ERR70 detected"))
        XCTAssertTrue(ERR70LogBuffer.containsERR70Marker("Camera reported err 70"))
        XCTAssertFalse(ERR70LogBuffer.containsERR70Marker("Normal live view frame"))
    }

    // MARK: - FocusPullCurve & Helpers

    func testFocusPullCurveNoRoundingDrift() {
        var curve = FocusPullCurve(easing: .easeInOut, durationSeconds: 2.0)
        curve.setPointA(100)
        curve.setPointB(227)

        XCTAssertTrue(curve.isConfigured)
        XCTAssertEqual(curve.sample(elapsed: 0.0)?.targetStepPosition, 100)
        XCTAssertEqual(curve.sample(elapsed: 2.0)?.targetStepPosition, 227)
        XCTAssertEqual(curve.sample(elapsed: 1.0)?.velocityMultiplier ?? 0.0, 3.0, accuracy: 0.0001)

        let deltas = curve.stepDeltas(totalTicks: 60)
        XCTAssertEqual(deltas.reduce(0, +), 127)

        curve.swapPoints()
        XCTAssertEqual(curve.pointA?.stepPosition, 227)
        XCTAssertEqual(curve.pointB?.stepPosition, 100)
    }

    func testIntervalPowerSaverAndExternalMonitorConfig() {
        let saver = IntervalPowerSaver(isEnabled: true, dimAfterSeconds: 10, dimmedBrightness: 0.05)
        XCTAssertEqual(saver.begin(currentBrightness: 0.8, now: 0).targetBrightness, 0.8)
        XCTAssertFalse(saver.evaluate(now: 5).isDimmed)
        XCTAssertTrue(saver.evaluate(now: 12).isDimmed)
        XCTAssertEqual(saver.registerUserTouch(now: 12).targetBrightness, 0.8)
        XCTAssertEqual(saver.end().targetBrightness, 0.8)

        let ext = ExternalMonitorConfig(cleanFeedEnabled: true, showRecordingTally: true, tallyBorderWidth: 6)
        XCTAssertFalse(ext.isHUDChromeVisible)
        XCTAssertTrue(ext.shouldRenderTallyOverlay(isRecording: true))
        XCTAssertFalse(ext.shouldRenderTallyOverlay(isRecording: false))
    }
}
