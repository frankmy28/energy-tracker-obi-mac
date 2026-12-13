import Charts
import SwiftData
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Reading.timestamp) private var readings: [Reading]
    @State private var range: TimeRange = .day
    @State private var customFrom: Date = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customTo: Date = Date()
    @State private var exportMessage: String?

    var body: some View {
        let viewModel = DashboardViewModel(readings: readings, range: range, customFrom: customFrom, customTo: customTo)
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

                HStack(spacing: 16) {
                    Picker("Range", selection: $range) {
                        ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 380)

                    if range == .custom {
                        DateRangePicker(from: $customFrom, to: $customTo)
                    }
                }
                if range == .custom {
                    HistoryImportBar(from: customFrom, oldestStored: readings.first?.timestamp)
                }

                RangeSummaryView(summary: viewModel.summary)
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

/// Two date pickers (whole days, both inclusive). Each limits the other so From never passes To.
struct DateRangePicker: View {
    /// Earliest selectable day. Older data can be loaded from OBI on demand, so this is not tied
    /// to what is stored locally.
    static let earliestSelectable = DateComponents(calendar: .current, year: 2020, month: 1, day: 1).date ?? .distantPast

    @Binding var from: Date
    @Binding var to: Date

    var body: some View {
        let lowerBound = min(Self.earliestSelectable, from)
        let today = max(Date(), to)
        HStack(spacing: 8) {
            DatePicker("From", selection: $from, in: Self.ordered(lowerBound, to), displayedComponents: .date)
            DatePicker("To", selection: $to, in: Self.ordered(from, today), displayedComponents: .date)
        }
        .datePickerStyle(.compact)
        .fixedSize()
    }

    /// A closed range that never traps, whatever order the bounds come in.
    static func ordered(_ a: Date, _ b: Date) -> ClosedRange<Date> {
        min(a, b)...max(a, b)
    }
}

/// Offers to fetch readings older than the oldest stored one when the From date asks for them.
private struct HistoryImportBar: View {
    @Environment(AppModel.self) private var model
    let from: Date
    let oldestStored: Date?

    var body: some View {
        let needsOlder = oldestStored.map { Calendar.current.startOfDay(for: from) < $0 } ?? false
        switch model.historyImport {
        case .running(let progress):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                if let progress {
                    Text("Loading older data… reached \(progress.reachedDate.formatted(date: .abbreviated, time: .omitted)), \(progress.insertedSoFar) readings so far")
                } else {
                    Text("Loading older data…")
                }
                Button("Cancel") { model.cancelHistoryImport() }
            }
            .font(.callout)
        case .finished(let message) where !needsOlder:
            Label(message, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
        case .failed(let message):
            HStack {
                Label("Loading older data failed: \(message)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if needsOlder { Button("Retry") { model.importHistory(from: from) } }
            }
            .font(.callout)
        default:
            if needsOlder, let oldestStored {
                HStack(spacing: 8) {
                    Text("Stored data starts \(oldestStored.formatted(date: .abbreviated, time: .omitted)).")
                        .foregroundStyle(.secondary)
                    Button("Load older data from OBI") { model.importHistory(from: from) }
                }
                .font(.callout)
            }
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

struct RangeSummaryView: View {
    let summary: RangeSummary?

    var body: some View {
        GroupBox {
            if let summary {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        StatusItem(title: "Start") { reading(summary.startKwh, at: summary.startDate) }
                        StatusItem(title: "End") { reading(summary.endKwh, at: summary.endDate) }
                        StatusItem(title: "Consumed", value: Formatters.kwh(summary.consumedKwh))
                        StatusItem(title: "Per day", value: summary.perDayKwh.map(Formatters.kwh) ?? "–")
                        StatusItem(title: "Per year (projected)", value: summary.perYearKwh.map(Formatters.kwhWhole) ?? "–")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            } else {
                Text("No readings in this range.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        } label: {
            Text("Selected range")
        }
    }

    private func reading(_ kwh: Double, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Formatters.kwh(kwh))
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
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
