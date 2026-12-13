import Charts
import SwiftData
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Reading.timestamp) private var readings: [Reading]
    @State private var range: TimeRange = .day
    @State private var exportMessage: String?

    var body: some View {
        let viewModel = DashboardViewModel(readings: readings, range: range)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.settings.isConfigured {
                    SetupHint()
                }
                if let error = model.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                StatusCardView(latest: readings.last, device: model.device, lastSuccess: model.lastSuccess, isPolling: model.isPolling)

                Picker("Range", selection: $range) {
                    ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)

                MeterChartView(points: viewModel.chartPoints)
                DailyConsumptionListView(days: viewModel.dailyConsumption, total: viewModel.totalInRange)
            }
            .padding()
        }
        .frame(minWidth: 640, minHeight: 560)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    model.refreshNow()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.isPolling)
                Button {
                    exportMessage = CSVExportController.export(readings)
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .disabled(readings.isEmpty)
            }
        }
        .alert("Export", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
            Button("OK") { exportMessage = nil }
        } message: {
            Text(exportMessage ?? "")
        }
    }
}

private struct SetupHint: View {
    var body: some View {
        HStack {
            Label("Enter your OBI account in Settings to start collecting readings.", systemImage: "person.crop.circle.badge.questionmark")
            Spacer()
            SettingsLink { Text("Open Settings…") }
        }
        .padding(10)
        .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct StatusCardView: View {
    let latest: Reading?
    let device: DeviceStatus?
    let lastSuccess: Date?
    let isPolling: Bool

    var body: some View {
        let isOnline = device?.isOnline ?? latest?.isOnline
        let battery = device?.batteryLevel ?? latest?.batteryLevel
        let lastRecord = device?.lastRecordReceivedAt ?? latest?.timestamp

        GroupBox {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    StatusItem(title: "Meter reading", value: latest.map { Formatters.kwh($0.meterReadingKwh) } ?? "–")
                    StatusItem(title: "Feed-in", value: latest?.feedInKwh.map(Formatters.kwh) ?? "–")
                    StatusItem(title: "Status") {
                        Label(isOnline.map { $0 ? "Online" : "Offline" } ?? "Unknown", systemImage: "circle.fill")
                            .foregroundStyle(isOnline == true ? .green : (isOnline == false ? .red : .secondary))
                    }
                    StatusItem(title: "Battery", value: battery.map { "\(Int($0.rounded())) %" } ?? "–")
                }
                GridRow {
                    StatusItem(title: "Last record") {
                        if let lastRecord {
                            Text("\(lastRecord, style: .relative) ago")
                        } else {
                            Text("–")
                        }
                    }
                    StatusItem(title: "Signal", value: device?.connectionStrength ?? latest?.connectionStrength ?? "–")
                    StatusItem(title: "Last sync") {
                        if isPolling {
                            ProgressView().controlSize(.small)
                        } else if let lastSuccess {
                            Text(lastSuccess, style: .time)
                        } else {
                            Text("–")
                        }
                    }
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Text("Status")
        }
    }
}

private struct StatusItem<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content.font(.title3.monospacedDigit())
        }
    }
}

extension StatusItem where Content == Text {
    init(title: String, value: String) {
        self.init(title: title) { Text(value) }
    }
}

struct MeterChartView: View {
    let points: [MeterSample]

    var body: some View {
        GroupBox("Meter reading") {
            if points.isEmpty {
                ContentUnavailableView("No readings in this range", systemImage: "chart.xyaxis.line")
                    .frame(height: 240)
            } else {
                Chart(points, id: \.timestamp) { point in
                    LineMark(x: .value("Time", point.timestamp), y: .value("kWh", point.kwh))
                        .interpolationMethod(.monotone)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartYAxisLabel("kWh")
                .frame(height: 240)
                .padding(4)
            }
        }
    }
}

struct DailyConsumptionListView: View {
    let days: [DailyConsumption]
    let total: Double

    var body: some View {
        GroupBox {
            if days.isEmpty {
                Text("No data yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(days) { day in
                        HStack {
                            Text(day.day, format: .dateTime.weekday(.abbreviated).day().month().year())
                            Spacer()
                            Text(Formatters.kwh(day.kwh)).monospacedDigit()
                        }
                        .padding(.vertical, 4)
                        Divider()
                    }
                    HStack {
                        Text("Total").bold()
                        Spacer()
                        Text(Formatters.kwh(total)).bold().monospacedDigit()
                    }
                    .padding(.top, 4)
                }
                .padding(4)
            }
        } label: {
            Text("Daily consumption (last − first reading of each day)")
        }
    }
}
