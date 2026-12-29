import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

    private var pairedDevices: [TrackedDevice] {
        model.devices.filter { $0.kind == .pairedBluetooth }
    }

    private var nearbyDevices: [TrackedDevice] {
        model.devices.filter { $0.kind == .nearbyBLE }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                protectionCard
                deviceCard
                tuningCard
                if !model.isPracticing { permissionCard }
                optionsCard
                compatibilityNote
            }
            .padding(24)
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 650, idealHeight: 760)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $model.isCalibrationPresented, onDismiss: model.cancelCalibration) {
            CalibrationView(model: model)
        }
        .alert(
            "Proximity Lock",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 42))
                .foregroundStyle(.blue.gradient)
                .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text("Proximity Lock")
                    .font(.title.bold())
                Text("Automatic locking, tuned to your device")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var protectionCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: model.menuBarSymbol)
                    .font(.system(size: 30))
                    .foregroundStyle(statusColor)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.statusTitle)
                        .font(.title3.bold())
                    Text(model.statusDetail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.isPracticing ? "End Practice" : (model.isArmed ? "Stop Protection" : "Start Protection")) {
                    if model.isPracticing { model.setPractice(false) }
                    else { model.setArmed(!model.isArmed) }
                }
                .buttonStyle(.borderedProminent)
                .tint(model.isArmed ? .red : .blue)
                .controlSize(.large)
                .disabled(!model.isArmed && model.selectedDevice == nil)
            }

            if model.isPracticing {
                Label("Practice only · Simulated locks: \(model.practiceCount)", systemImage: "figure.walk")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.blue)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !model.isArmed {
                HStack {
                    Text("Try the countdown without locking your Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Start Practice") { model.setPractice(true) }
                        .disabled(model.selectedDevice == nil || !model.isSessionActive)
                }
            }
            Divider()

            HStack(spacing: 10) {
                readinessPill(
                    title: model.selectedDevice == nil ? "Choose device" : "Device selected",
                    symbol: model.selectedDevice == nil ? "circle" : "checkmark.circle.fill",
                    ready: model.selectedDevice != nil
                )
                readinessPill(
                    title: model.bluetoothStateText,
                    symbol: model.bluetoothStateText == "Bluetooth on" ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    ready: model.bluetoothStateText == "Bluetooth on"
                )
                readinessPill(
                    title: model.isPracticing ? "No locking" : (model.hasAccessibilityPermission ? "Lock allowed" : "Lock permission"),
                    symbol: model.isPracticing ? "lock.open" : (model.hasAccessibilityPermission ? "checkmark.circle.fill" : "exclamationmark.circle.fill"),
                    ready: model.isPracticing || model.hasAccessibilityPermission
                )
                Spacer(minLength: 0)
            }
        }
        .cardStyle()
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                sectionTitle("Choose and test your device", symbol: "dot.radiowaves.left.and.right")
                Spacer()
                if model.isScanning {
                    ProgressView()
                        .controlSize(.small)
                    Text("Scanning")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Picker("Device", selection: Binding(
                    get: { model.selectedDeviceID },
                    set: { model.selectDevice(id: $0) }
                )) {
                    Text("Select a device…").tag("")
                    if !pairedDevices.isEmpty {
                        Section("Paired Bluetooth devices") {
                            ForEach(pairedDevices) { device in
                                Label(device.name, systemImage: device.kind.symbol).tag(device.id)
                            }
                        }
                    }
                    if !nearbyDevices.isEmpty {
                        Section("Nearby BLE advertisers") {
                            ForEach(nearbyDevices) { device in
                                Label(device.name, systemImage: device.kind.symbol).tag(device.id)
                            }
                        }
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Button {
                    model.manualRefresh()
                } label: {
                    Label("Scan", systemImage: "arrow.clockwise")
                }
            }

            if model.selectedDevice != nil {
                Divider()
                HStack(spacing: 14) {
                    SignalMeterView(
                        rssi: model.currentRSSI,
                        threshold: Int(model.threshold),
                        quality: model.signalQuality
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(model.currentRSSI.map { "\($0) dBm" } ?? (model.currentSignal.presence == .missing ? "No signal" : "Connected"))
                                .font(.headline.monospacedDigit())
                            Text(model.signalQuality.rawValue)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Text("\(model.signalSummary) · Trigger \(Int(model.threshold)) dBm")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.currentProfileIsCalibrated {
                        Label("Calibrated", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    Button("Calibrate…") { model.beginCalibration() }
                        .disabled(model.isPracticing)
                        .help("Measure a device-specific lock boundary")
                }
            } else {
                Text("Pair the device in macOS first, or keep a BLE device advertising and click Scan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    private var tuningCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Sensitivity", symbol: "slider.horizontal.3")

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock boundary")
                    Text("Higher values lock at a shorter distance")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(model.threshold)) dBm")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $model.threshold, in: -95 ... -50, step: 1) {
                Text("Signal threshold")
            } minimumValueLabel: {
                Text("Far").font(.caption)
            } maximumValueLabel: {
                Text("Near").font(.caption)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Confirmation time")
                    Text("Device must stay away this long before locking")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Stepper(
                    "\(Int(model.graceSeconds)) seconds",
                    value: $model.graceSeconds,
                    in: 5 ... 120,
                    step: 5
                )
                .fixedSize()
            }

            Text(model.currentProfileIsCalibrated
                 ? "These settings are saved only for this device. Calibration has already tuned its boundary."
                 : "For best accuracy, use Calibrate. Settings are saved separately for every device.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .cardStyle()
    }

    private var permissionCard: some View {
        HStack(spacing: 12) {
            Image(systemName: model.hasAccessibilityPermission ? "checkmark.shield.fill" : "hand.raised.fill")
                .font(.title2)
                .foregroundStyle(model.hasAccessibilityPermission ? .green : .orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.hasAccessibilityPermission ? "Screen locking is ready" : "Allow screen locking")
                    .font(.headline)
                Text("Used only to send macOS’s standard Control–Command–Q lock shortcut")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.hasAccessibilityPermission {
                Button("Test Lock…") { model.testLock() }
            } else {
                Button("Grant Permission") { model.requestAccessibilityPermission() }
                    .buttonStyle(.borderedProminent)
                Button("Open Settings") { model.openAccessibilitySettings() }
            }
        }
        .cardStyle()
    }

    private var optionsCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Launch at Login")
                    .font(.headline)
                Text("Keep protection available after restarting your Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            .labelsHidden()
        }
        .cardStyle()
    }

    private var compatibilityNote: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("For reliable phone detection", systemImage: "info.circle.fill")
                .font(.subheadline.bold())
            Text("Try Practice before relying on a device. BLE devices need regular advertisements. A connected headset without a signal reading can only report disconnection. A silent phone or a changing Bluetooth identifier can look like an absence.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func readinessPill(title: String, symbol: String, ready: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(ready ? .green : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background((ready ? Color.green : Color.secondary).opacity(0.09), in: Capsule())
    }

    private func sectionTitle(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.headline)
    }

    private var statusColor: Color {
        switch model.phase {
        case .safe: return .green
        case .warning: return .orange
        case .lockedUntilReturn: return .blue
        case .disarmed, .paused, .waitingForDevice: return .secondary
        }
    }
}

private struct SignalMeterView: View {
    let rssi: Int?
    let threshold: Int
    let quality: SignalQuality

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0 ..< 5, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < activeBars ? activeColor : Color.secondary.opacity(0.16))
                    .frame(width: 7, height: CGFloat(8 + index * 4))
            }
        }
        .frame(width: 48, height: 28, alignment: .bottomLeading)
        .accessibilityLabel("Signal quality \(quality.rawValue)")
    }

    private var activeBars: Int {
        guard let rssi else { return quality == .connectionOnly ? 5 : 0 }
        return min(5, max(1, Int(round((Double(rssi) + 100) / 11))))
    }

    private var activeColor: Color {
        guard let rssi else { return quality == .connectionOnly ? .blue : .secondary }
        return rssi < threshold ? .orange : .green
    }
}

private struct CalibrationView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: stageSymbol)
                .font(.system(size: 44))
                .foregroundStyle(.blue.gradient)
                .symbolRenderingMode(.hierarchical)
            VStack(spacing: 6) {
                Text(stageTitle)
                    .font(.title2.bold())
                Text(stageMessage)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.calibrationStage == .measuringNear || model.calibrationStage == .measuringBoundary {
                VStack(spacing: 9) {
                    ProgressView(value: model.calibrationProgress)
                    Text(model.calibrationLiveRSSI.map { "Live signal: \($0) dBm" } ?? "Waiting for signal…")
                        .font(.headline.monospacedDigit())
                }
            }

            if model.calibrationStage == .introduction {
                Label(
                    model.calibrationLiveRSSI.map { "Signal ready: \($0) dBm" } ?? "Waiting for a distance signal…",
                    systemImage: model.calibrationLiveRSSI == nil ? "antenna.radiowaves.left.and.right" : "checkmark.circle.fill"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(model.calibrationLiveRSSI == nil ? Color.secondary : Color.green)
            }

            if let result = model.calibrationRecommendation,
               model.calibrationStage == .result {
                VStack(spacing: 9) {
                    resultRow("Nearby", value: "\(result.nearRSSI) dBm")
                    resultRow("Chosen boundary", value: "\(result.boundaryRSSI) dBm")
                    Divider()
                    resultRow("Recommended trigger", value: "\(result.recommendedThreshold) dBm")
                    Label(result.quality.rawValue, systemImage: result.separation >= 6 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(result.separation >= 6 ? .green : .orange)
                }
                .padding(14)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }

            Spacer(minLength: 0)
            HStack {
                Button("Cancel", role: .cancel) { model.cancelCalibration() }
                Spacer()
                stageActionButton
            }
        }
        .padding(28)
        .frame(width: 470, height: 430)
        .interactiveDismissDisabled(model.calibrationStage == .measuringNear || model.calibrationStage == .measuringBoundary)
    }

    @ViewBuilder
    private var stageActionButton: some View {
        switch model.calibrationStage {
        case .introduction:
            Button("Measure Nearby Signal") { model.startNearCalibration() }
                .buttonStyle(.borderedProminent)
                .disabled(model.calibrationLiveRSSI == nil)
        case .measuringNear, .measuringBoundary:
            EmptyView()
        case .moveToBoundary:
            Button("Measure Boundary") { model.startBoundaryCalibration() }
                .buttonStyle(.borderedProminent)
        case .result:
            Button("Use Recommended Setting") { model.applyCalibration() }
                .buttonStyle(.borderedProminent)
        case .failed:
            Button("Try Again") { model.retryCalibration() }
                .buttonStyle(.borderedProminent)
        }
    }

    private var stageTitle: String {
        switch model.calibrationStage {
        case .introduction: return "Calibrate \(model.calibrationDeviceName)"
        case .measuringNear: return "Measuring nearby signal"
        case .moveToBoundary: return "Choose your lock boundary"
        case .measuringBoundary: return "Measuring boundary signal"
        case .result: return "Calibration complete"
        case .failed: return "Couldn’t complete calibration"
        }
    }

    private var stageMessage: String {
        switch model.calibrationStage {
        case .introduction:
            return "Keep the device where it normally sits while you use your Mac. Hold it still, then begin the 8-second measurement."
        case .measuringNear:
            return "Keep the device still and nearby. Radio spikes are filtered automatically."
        case .moveToBoundary:
            return "Take the device to the farthest distance you still consider safe. Leave the Mac here, then start the 10-second measurement."
        case .measuringBoundary:
            return "Keep the device at your chosen boundary until measurement finishes."
        case .result:
            return "Proximity Lock compared both measurements and added a small safety margin."
        case .failed(let message):
            return message
        }
    }

    private var stageSymbol: String {
        switch model.calibrationStage {
        case .introduction: return "scope"
        case .measuringNear, .measuringBoundary: return "waveform.path.ecg"
        case .moveToBoundary: return "figure.walk"
        case .result: return "checkmark.seal.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func resultRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }
    }
}

private extension View {
    func cardStyle() -> some View {
        self
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            }
    }
}
