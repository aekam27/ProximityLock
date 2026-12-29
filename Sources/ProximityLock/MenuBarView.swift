import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: model.menuBarSymbol)
                    .font(.title2)
                    .foregroundStyle(statusColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.statusTitle)
                        .font(.headline)
                    Text(model.selectedDevice?.name ?? "No device selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Text(model.statusDetail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            if model.isPracticing {
                Text("Simulated locks: \(model.practiceCount)").font(.caption)
                Button("End Practice") { model.setPractice(false) }
            } else {
                Toggle("Monitoring armed", isOn: Binding(
                    get: { model.isArmed },
                    set: { model.setArmed($0) }
                ))
                .disabled(model.isCalibrationPresented)
            }

            Button {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            } label: {
                Label("Open Proximity Lock", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 285)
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
