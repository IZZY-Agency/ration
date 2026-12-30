import Charts
import SwiftUI

/// The Statistics window: what Claude Code and Codex used, per model and per
/// day, and what it would have cost at API list prices.
struct StatisticsView: View {
    static let defaultSize = CGSize(width: 720, height: 780)
    static let minimumSize = CGSize(width: 680, height: 480)

    @ObservedObject var model: StatisticsModel
    let onOpenFeatures: () -> Void
    @State private var hoveredDay: Date?
    @State private var viewer: UUID

    /// `viewer`: what its window closes the model with. `hoveredDay`: for
    /// snapshots, which have no pointer.
    init(model: StatisticsModel, viewer: UUID = UUID(), onOpenFeatures: @escaping () -> Void, hoveredDay: Date? = nil) {
        _viewer = State(initialValue: viewer)
        self.model = model
        self.onOpenFeatures = onOpenFeatures
        _hoveredDay = State(initialValue: hoveredDay)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.line)
            Group {
                if !model.isAnySourceEnabled {
                    offState
                } else {
                    ScrollView {
                        content
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.ink)
        .tint(Theme.gold)
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .onAppear { model.open(viewer) }
        .onDisappear { model.close(viewer) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Text(.statisticsTitle)
                .font(Theme.display(19, .semibold))
                .foregroundStyle(Theme.cream)
            if model.isAnySourceEnabled {
                Picker(selection: Binding(get: { model.period }, set: { model.setPeriod($0) })) {
                    ForEach(model.periods, id: \.self) { Text(verbatim: StatisticsCopy.period($0)).tag($0) }
                } label: {
                    Text(.statisticsPeriodLabel)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("statisticsPeriodPicker")
                Spacer()
                Picker(selection: Binding(get: { model.filter }, set: { model.setFilter($0) })) {
                    let filters = model.filters
                    let accounts = filters.filter(\.isAccount)
                    ForEach(filters.filter { !$0.isAccount }, id: \.self, content: filterOption)
                    if !accounts.isEmpty {
                        Divider()
                        ForEach(accounts, id: \.self, content: filterOption)
                    }
                } label: {
                    Text(.statisticsFilterLabel)
                }
                .labelsHidden()
                .frame(maxWidth: 200, alignment: .trailing)
                .accessibilityIdentifier("statisticsFilterPicker")
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func filterOption(_ filter: StatisticsFilter) -> some View {
        Text(verbatim: StatisticsCopy.filter(filter, accounts: model.accounts)).tag(filter)
    }

    // MARK: States

    private var offState: some View {
        VStack(spacing: 10) {
            Text(.statisticsOffTitle)
                .font(Theme.display(17, .semibold))
                .foregroundStyle(Theme.cream)
            Text(.statisticsOffBody)
                .font(Theme.mono(12))
                .foregroundStyle(Theme.creamDim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onOpenFeatures) { Text(.statisticsOpenFeatures) }
                .padding(.top, 4)
                .accessibilityIdentifier("statisticsOpenFeatures")
        }
        .frame(maxWidth: 440)
        .padding(24)
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            noticeLines
            if let statistics = model.statistics {
                if statistics.total.replies == 0 {
                    // What can't be read is no proof of no use.
                    if model.isComplete { note(.statisticsEmpty) }
                } else {
                    headline(statistics)
                    chart(statistics)
                    table(statistics)
                }
                footnotes(statistics)
            } else {
                note(.statisticsLoading)
            }
        }
    }

    /// Progress moves without a change to observe, so it is read on a clock,
    /// only while a pass runs.
    @ViewBuilder
    private var noticeLines: some View {
        if model.isCounting {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in notices(model.notices) }
        } else if !model.notices.isEmpty {
            notices(model.notices)
        }
    }

    private func notices(_ notices: [StatisticsModel.Notice]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(notices, id: \.self) { notice in
                HStack(spacing: 10) {
                    Text(verbatim: StatisticsCopy.notice(notice))
                        .font(Theme.mono(12))
                        .monospacedDigit()
                        .foregroundStyle(tint(notice))
                    if case .grantLost = notice {
                        Button(action: onOpenFeatures) { Text(.statisticsOpenFeatures) }
                            .controlSize(.small)
                    }
                }
            }
        }
        .accessibilityIdentifier("statisticsNotices")
    }

    private func tint(_ notice: StatisticsModel.Notice) -> Color {
        switch notice {
        case .counting: Theme.creamDim
        case .grantLost, .unreadable: Theme.warn
        case .failed: Theme.crit
        }
    }

    private func note(_ text: LocalizedStringResource) -> some View {
        Text(text).font(Theme.mono(12)).foregroundStyle(Theme.creamDim)
    }

    // MARK: Figures

    private func headline(_ statistics: UsageStatistics) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: StatisticsCopy.price(statistics.total))
                .font(Theme.mono(26, bold: true))
                .monospacedDigit()
                .foregroundStyle(Theme.cream)
            Text(verbatim: "\(StatisticsCopy.scope(model.filter, series: statistics.series, accounts: model.accounts)) · \(TokenBurnCopy.range(statistics.period))")
                .font(Theme.mono(12))
                .foregroundStyle(Theme.creamDim)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("statisticsHeadline")
    }

    private func swatch(_ series: StatisticsSeries) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(StatisticsPalette.color(series))
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }

    private struct Bar: Identifiable {
        struct ID: Hashable { let day: Date; let series: StatisticsSeries }
        let id: ID
        let value: PlanValue
        var dollars: Double { NSDecimalNumber(decimal: value.cents / 100).doubleValue }
    }

    private func bars(_ statistics: UsageStatistics) -> [Bar] {
        statistics.days.flatMap { day in
            statistics.series.compactMap { series in
                day.values[series].map { Bar(id: .init(day: day.day, series: series), value: $0) }
            }
        }
    }

    /// Every fifth day back from today (every day for a week), at midday.
    private func labelledDays(_ statistics: UsageStatistics) -> [Date] {
        let step = statistics.days.count > 10 ? 5 : 1
        return statistics.days.reversed().enumerated().filter { $0.offset % step == 0 }
            .map { $0.element.day.addingTimeInterval(12 * 3_600) }
    }

    private func chart(_ statistics: UsageStatistics) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Text(.statisticsChartTitle)
                    .font(Theme.display(14, .semibold))
                    .foregroundStyle(Theme.cream)
                Spacer()
                ForEach(statistics.series, id: \.self) { series in
                    HStack(spacing: 6) {
                        swatch(series)
                        Text(verbatim: StatisticsCopy.series(series))
                            .font(Theme.display(13))
                            .foregroundStyle(Theme.creamDim)
                    }
                }
            }
            Chart {
                // The hovered day's band, behind its bar.
                if let hoveredDay {
                    RectangleMark(xStart: .value("From", hoveredDay), xEnd: .value("To", Calendar.current.endOfDay(hoveredDay)))
                        .foregroundStyle(Theme.track)
                        .accessibilityHidden(true)
                }
                ForEach(bars(statistics)) { bar in
                    BarMark(x: .value("Day", bar.id.day, unit: .day), y: .value("Dollars", bar.dollars), width: .ratio(0.72))
                        .foregroundStyle(StatisticsPalette.color(bar.id.series))
                        .accessibilityLabel(Text(LocalizedStringResource.statisticsChartDay(
                            bar.id.day.formatted(date: .abbreviated, time: .omitted), StatisticsCopy.series(bar.id.series))))
                        .accessibilityValue(Text(verbatim: StatisticsCopy.price(bar.value)))
                }
            }
            // Room at the end, or the label under today's bar is dropped.
            .chartXScale(domain: domain(statistics), range: .plotDimension(endPadding: 8))
            .chartLegend(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Theme.line)
                    AxisValueLabel {
                        if let dollars = value.as(Double.self) {
                            Text(verbatim: UsageFormatters.usd(cents: Int((dollars * 100).rounded()), alertStyle: true))
                                .font(Theme.mono(11))
                                .foregroundStyle(Theme.creamFaint)
                        }
                    }
                }
            }
            .chartXAxis {
                // A label centred under its bar; the default puts
                // a date's label right of its tick.
                AxisMarks(values: labelledDays(statistics)) { value in
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                        if let day = value.as(Date.self) {
                            Text(day, format: .dateTime.day())
                                .font(Theme.mono(11))
                                .foregroundStyle(Theme.creamFaint)
                        }
                    }
                }
            }
            .chartOverlay { proxy in hoverLayer(proxy, statistics) }
            .frame(height: 220)
            .accessibilityIdentifier("statisticsChart")
        }
    }

    private func domain(_ statistics: UsageStatistics) -> ClosedRange<Date> {
        let first = statistics.days.first?.day ?? statistics.period.start
        let last = statistics.days.last?.day ?? first
        return first...Calendar.current.endOfDay(last)
    }

    /// Follows the pointer and shows the day under it.
    private func hoverLayer(_ proxy: ChartProxy, _ statistics: UsageStatistics) -> some View {
        GeometryReader { geometry in
            let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
            ZStack(alignment: .topLeading) {
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let point) = phase, plot.contains(point),
                              let date: Date = proxy.value(atX: point.x - plot.minX)
                        else {
                            hoveredDay = nil
                            return
                        }
                        let day = statistics.days.last { $0.day <= date }?.day
                        if day != hoveredDay { hoveredDay = day }
                    }
                if let day = statistics.days.first(where: { $0.day == hoveredDay }), let x = proxy.position(forX: day.day) {
                    let onRight = x > plot.width / 2
                    StatisticsDayCard(day: day, series: statistics.series)
                        .frame(width: plot.width, alignment: onRight ? .trailing : .leading)
                        .offset(x: onRight ? plot.minX + x - plot.width - 8 : plot.minX + x + 32, y: plot.minY + 4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    // MARK: Table

    private func table(_ statistics: UsageStatistics) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                Text(.statisticsColumnModel).gridColumnAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text(.statisticsColumnInput)
                Text(.statisticsColumnCacheWrite)
                Text(.statisticsColumnCacheRead)
                Text(.statisticsColumnOutput)
                Text(.statisticsColumnPrice)
            }
            .font(Theme.display(13))
            .foregroundStyle(Theme.creamDim)
            .lineLimit(1)
            .padding(.bottom, 8)
            .accessibilityHidden(true)
            ForEach(statistics.models) { entry in
                Divider().overlay(Theme.line)
                row(StatisticsCopy.modelName(entry.model), entry.series, entry.tokens, entry.value)
            }
            Divider().overlay(Theme.line2)
            row(LocalizedStringResource.statisticsTotal.string(in: .current), nil, statistics.tokens, statistics.total)
        }
        .accessibilityIdentifier("statisticsTable")
    }

    private func row(_ name: String, _ series: StatisticsSeries?, _ tokens: TokenCounts, _ value: PlanValue) -> some View {
        let input = TokenBurnCopy.tokens(tokens.input), write = TokenBurnCopy.tokens(tokens.cacheWrite)
        let read = TokenBurnCopy.tokens(tokens.cacheRead), output = TokenBurnCopy.tokens(tokens.output)
        let price = StatisticsCopy.price(value)
        return GridRow {
            HStack(spacing: 8) {
                if let series { swatch(series) }
                Text(verbatim: name)
                    .font(Theme.display(14, series == nil ? .semibold : .medium))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LocalizedStringResource.statisticsRowSpoken(name, input, write, read, output, price)))
            Group {
                Text(verbatim: input)
                Text(verbatim: write)
                Text(verbatim: read)
                Text(verbatim: output)
                Text(verbatim: price)
                    .font(value.hasNoListPrice ? Theme.mono(12) : Theme.mono(13, bold: true))
                    .foregroundStyle(value.hasNoListPrice ? Theme.creamDim : Theme.cream)
            }
            .font(Theme.mono(13))
            .monospacedDigit()
            .foregroundStyle(Theme.cream)
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
        }
        .padding(.vertical, 9)
    }

    // MARK: Footnotes

    private func footnotes(_ statistics: UsageStatistics) -> some View {
        let counted = model.countedThrough
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(UsageSource.allCases.filter { source in counted.contains { $0.source == source } }, id: \.self) { source in
                Text(verbatim: StatisticsCopy.estimate(source))
            }
            ForEach(counted, id: \.source) { entry in
                Text(.statisticsFootnoteCountedThrough(StatisticsCopy.source(entry.source), TokenBurnCopy.moment(entry.date)))
            }
            if !statistics.total.isComplete { Text(.statisticsFootnoteAtLeast) }
            if model.filter.isAccount {
                Text(.statisticsFootnoteAccount)
                if model.filters.contains(.source(.codex)) { Text(.statisticsFootnoteCodexNotSplit) }
            }
        }
        .font(Theme.mono(11))
        .foregroundStyle(Theme.creamFaint)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("statisticsFootnotes")
    }
}

/// The hovered day: its date, each series' price, and the total.
struct StatisticsDayCard: View {
    let day: UsageStatistics.Day
    let series: [StatisticsSeries]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                Text(verbatim: day.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .foregroundStyle(Theme.creamDim)
                Text(verbatim: StatisticsCopy.price(day.total))
                    .font(Theme.mono(12, bold: true))
                    .gridColumnAlignment(.trailing)
            }
            ForEach(series.filter { day.values[$0] != nil }, id: \.self) { series in
                GridRow {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(StatisticsPalette.color(series)).frame(width: 9, height: 9)
                        Text(verbatim: StatisticsCopy.series(series))
                    }
                    Text(verbatim: StatisticsCopy.price(day.values[series] ?? PlanValue()))
                }
            }
        }
        .font(Theme.mono(12))
        .monospacedDigit()
        .foregroundStyle(Theme.cream)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line2))
    }
}
