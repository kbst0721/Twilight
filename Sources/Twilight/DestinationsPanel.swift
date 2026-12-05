import SwiftUI
import AppKit

// MARK: - Lower third: list on the left, details on the right

struct DestinationsPanel: View {
    @Bindable var model: DestinationsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                DestinationList(model: model)
                    .frame(width: max(DS.Size.listMinWidth, proxy.size.width * 0.5))

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: DS.Line.hairline)
                    .padding(.vertical, DS.Space.panel)

                ZStack {
                    if let destination = model.selected {
                        DestinationDetail(model: model, destination: destination)
                            .id(destination.id)
                            .transition(.opacity)
                    } else {
                        DestinationSummary(model: model)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(DS.Motion.adapt(DS.Motion.standard, reduceMotion: reduceMotion), value: model.selectedID)
            }
        }
    }
}

// MARK: - List

struct DestinationList: View {
    @Bindable var model: DestinationsModel

    var body: some View {
        let rows = model.visible

        VStack(alignment: .leading, spacing: 0) {
            header(count: rows.count)
                .padding(.horizontal, DS.Space.panel)
                .padding(.top, DS.Space.panel - 2)
                .padding(.bottom, DS.Space.stack)

            if model.all.isEmpty {
                EmptyMessage(
                    symbol: "globe",
                    title: L.t("No Remote Connections"),
                    message: L.t("Destinations appear here as soon as an app connects to the internet.")
                )
            } else if rows.isEmpty {
                EmptyMessage(
                    symbol: "magnifyingglass",
                    title: L.t("No Matches"),
                    message: L.t("Try a different search or filter.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(rows) { destination in
                            DestinationRow(
                                destination: destination,
                                selected: model.selectedID == destination.id,
                                showsTraffic: model.hasTraffic
                            ) {
                                model.toggleSelection(destination.id)
                            }
                        }
                    }
                    .padding(.horizontal, DS.Space.stack)
                    .padding(.bottom, DS.Space.stack)
                }
                .scrollIndicators(.automatic)
            }

            Hairline()
                .padding(.horizontal, DS.Space.panel)
            AccessFooter(access: model.access)
                .padding(.horizontal, DS.Space.panel)
                .padding(.vertical, 9)
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: DS.Space.stack) {
            Text(L.t("Destinations"))
                .font(DS.Typo.title)
            Text(Fmt.integer(count))
                .font(DS.Typo.number)
                .tertiaryText()
                .contentTransition(.numericText())

            if model.hasFilters {
                FilterChip(model: model)
            }

            Spacer(minLength: DS.Space.stack)

            SearchField(text: $model.search)

            Menu {
                Picker(L.t("Sort"), selection: $model.sort) {
                    ForEach(SortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: DS.Size.controlSymbol, weight: .medium))
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L.t("Sort"))

            Menu {
                Picker(L.t("Filter by App"), selection: $model.appFilter) {
                    Text(L.t("All Apps")).tag(String?.none)
                    ForEach(model.appOptions, id: \.self) { app in
                        Text(app).tag(Optional(app))
                    }
                }
                .pickerStyle(.inline)

                Picker(L.t("Filter by Country"), selection: $model.countryFilter) {
                    Text(L.t("All Countries")).tag(String?.none)
                    ForEach(model.countryOptions) { option in
                        Text(option.name).tag(Optional(option.code))
                    }
                }
                .pickerStyle(.inline)

                if model.hasFilters {
                    Divider()
                    Button(L.t("Clear Filters")) { model.clearFilters() }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: DS.Size.controlSymbol, weight: .medium))
                    .foregroundStyle(model.hasFilters ? DS.Tint.accent : Color.primary)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L.t("Filter"))
        }
        .frame(height: 28)
    }
}

// MARK: - Row

struct DestinationRow: View {
    let destination: Destination
    let selected: Bool
    let showsTraffic: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(destination.place)
                        .font(DS.Typo.bodyStrong)
                        .foregroundStyle(destination.geo == nil ? .secondary : .primary)
                        .lineLimit(1)

                    HStack(spacing: DS.Space.stack) {
                        Text(destination.hostLabel)
                            .font(DS.Typo.address)
                            .secondaryText()
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(destination.primaryApp)
                            .font(DS.Typo.caption)
                            .tertiaryText()
                            .lineLimit(1)
                            .layoutPriority(-1)
                    }
                }

                Spacer(minLength: DS.Space.stack)

                VStack(alignment: .trailing, spacing: 3) {
                    if showsTraffic {
                        Text(Fmt.rate(destination.totalRate))
                            .font(DS.Typo.number)
                            .contentTransition(.numericText())
                        Text(L.connections(destination.connectionCount))
                            .font(DS.Typo.caption)
                            .tertiaryText()
                            .contentTransition(.numericText())
                    } else {
                        Text(L.connections(destination.connectionCount))
                            .font(DS.Typo.number)
                            .secondaryText()
                            .contentTransition(.numericText())
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, DS.Space.rowH)
            .padding(.vertical, DS.Space.rowV)
            .background(RowHighlight(selected: selected, hovered: hovered))
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(DS.Motion.quick, value: hovered)
        .animation(DS.Motion.quick, value: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Details (something selected)

struct DestinationDetail: View {
    let model: DestinationsModel
    let destination: Destination

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: DS.Space.stack) {
                Text(destination.place)
                    .font(DS.Typo.title)
                    .lineLimit(1)
                Spacer(minLength: DS.Space.stack)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(destination.id, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: DS.Size.controlSymbol, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help(L.t("Copy IP Address"))
                .accessibilityLabel(L.t("Copy IP Address"))

                Button {
                    model.clearSelection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: DS.Size.controlSymbol, weight: .medium))
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)
                .help(L.t("Clear Selection"))
                .accessibilityLabel(L.t("Clear Selection"))
            }
            .frame(height: 28)

            ScrollView {
                HStack(alignment: .top, spacing: 22) {
                    identity
                        .frame(maxWidth: .infinity, alignment: .leading)
                    metrics
                        .frame(width: 200)
                }
                .padding(.bottom, DS.Space.stack)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, DS.Space.panel + 2)
        .padding(.top, DS.Space.panel - 2)
    }

    // Left column: who and where.
    private var identity: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: DS.Space.gridColumn, verticalSpacing: DS.Space.gridRow) {
            infoRow(L.t("IP Address"), destination.id, mono: true)
            infoRow(L.t("Hostname"), hostnameText, mono: destination.hostname != nil, muted: destination.hostname == nil)
            infoRow(L.t("Location"), locationText, muted: destination.geo == nil)
            if let geo = destination.geo {
                infoRow(L.t("Coordinates"), Fmt.coordinate(lat: geo.latitude, lon: geo.longitude))
                if !geo.isp.isEmpty {
                    infoRow(L.t("Provider"), geo.isp)
                }
            }
            infoRow(L.t("Used By"), destination.apps.joined(separator: ", "))
        }
    }

    // Right column: numbers, monospaced and right-aligned.
    private var metrics: some View {
        VStack(alignment: .leading, spacing: DS.Space.gridRow) {
            metricRow(L.t("Connections"), Fmt.integer(destination.connectionCount))
            metricRow(L.t("Received"), destination.received.map(Fmt.rate) ?? L.t("Not Available"), muted: destination.received == nil)
            metricRow(L.t("Sent"), destination.sent.map(Fmt.rate) ?? L.t("Not Available"), muted: destination.sent == nil)
            if let km = destination.distanceKm {
                metricRow(L.t("Distance"), Fmt.distance(km))
            }
            metricRow(L.t("Remote Ports"), portsText)
            metricRow(L.t("Protocol"), destination.protocols.map(\.rawValue).joined(separator: ", "))
            metricRow(L.t("State"), destination.states.map(\.title).joined(separator: ", "))
        }
    }

    private var hostnameText: String {
        if let host = destination.hostname { return host }
        return model.isResolving(destination.id) ? L.t("Resolving…") : L.t("Not Available")
    }

    private var locationText: String {
        guard let geo = destination.geo else { return L.t("Locating…") }
        return [geo.city, geo.region, geo.country]
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { parts, item in
                if parts.last != item { parts.append(item) }
            }
            .joined(separator: ", ")
    }

    private var portsText: String {
        destination.remotePorts.prefix(4).map { port in
            if let name = WellKnownPorts.name(for: port) { return "\(port) \(name)" }
            return "\(port)"
        }
        .joined(separator: ", ")
    }

    private func infoRow(_ label: String, _ value: String, mono: Bool = false, muted: Bool = false) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label)
                .font(DS.Typo.label)
                .secondaryText()
                .lineLimit(1)
                .gridColumnAlignment(.leading)
            Text(value)
                .font(mono ? DS.Typo.address : DS.Typo.body)
                .foregroundStyle(muted ? .tertiary : .primary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .localizedLineSpacing()
        }
    }

    private func metricRow(_ label: String, _ value: String, muted: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(DS.Typo.label)
                .secondaryText()
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(value)
                .font(DS.Typo.number)
                .foregroundStyle(muted ? .tertiary : .primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.numericText())
        }
    }
}

// MARK: - Summary (nothing selected)

struct DestinationSummary: View {
    let model: DestinationsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: L.t("Overview"))
                .frame(height: 28)

            HStack(alignment: .firstTextBaseline, spacing: 28) {
                metric(Fmt.integer(model.connectionCount), L.t("Connections"))
                metric(Fmt.integer(model.countryCount), L.t("Countries"))
                metric(Fmt.integer(model.appCount), L.t("Apps"))
                Spacer(minLength: 0)
            }

            if !model.all.isEmpty {
                HStack(alignment: .top, spacing: 28) {
                    ranking(L.t("Top Countries"), model.topCountries)
                    ranking(L.t("Top Apps"), model.topApps)
                }
            }

            Spacer(minLength: 0)

            Text(L.t("Select a destination to see where it is and which app is using it."))
                .font(DS.Typo.caption)
                .secondaryText()
                .localizedLineSpacing()
            Text(L.t("Locations are estimated from IP addresses using ip-api.com."))
                .font(DS.Typo.caption)
                .tertiaryText()
                .localizedLineSpacing()
        }
        .padding(.horizontal, DS.Space.panel + 2)
        .padding(.top, DS.Space.panel - 2)
        .padding(.bottom, DS.Space.panel)
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(DS.Typo.metric)
                .contentTransition(.numericText())
            Text(label)
                .font(DS.Typo.caption)
                .secondaryText()
        }
    }

    private func ranking(_ title: String, _ items: [RankedItem]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(DS.Typo.section)
                .secondaryText()
            ForEach(items) { item in
                HStack(spacing: 10) {
                    Text(item.name)
                        .font(DS.Typo.body)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(Fmt.integer(item.count))
                        .font(DS.Typo.number)
                        .tertiaryText()
                        .contentTransition(.numericText())
                }
            }
        }
        .frame(maxWidth: 220, alignment: .leading)
    }
}

// MARK: - Small pieces

struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .tertiaryText()
            TextField(L.t("Search Destinations"), text: $text)
                .textFieldStyle(.plain)
                .font(DS.Typo.caption)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .tertiaryText()
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 170, height: 26)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }
}

/// Shows the active filter and clears it in one click.
struct FilterChip: View {
    let model: DestinationsModel

    private var title: String {
        var parts: [String] = []
        if let app = model.appFilter { parts.append(app) }
        if let code = model.countryFilter {
            parts.append(model.countryOptions.first { $0.code == code }?.name ?? code)
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button {
            model.clearFilters()
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(DS.Typo.caption)
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(DS.Tint.accent)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(DS.Tint.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
        .help(L.t("Clear Filters"))
        .transition(.opacity)
    }
}

struct EmptyMessage: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .light))
                .tertiaryText()
            Text(title)
                .font(DS.Typo.bodyStrong)
            Text(message)
                .font(DS.Typo.caption)
                .secondaryText()
                .multilineTextAlignment(.center)
                .localizedLineSpacing()
                .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(DS.Space.panel)
    }
}

/// One quiet line at the bottom of the list: whose connections are shown, and the way to see all.
struct AccessFooter: View {
    let access: PrivilegedAccess

    var body: some View {
        HStack(spacing: DS.Space.stack) {
            switch access.state {
            case .active:
                Text(L.t("Showing All Connections"))
                    .font(DS.Typo.caption)
                    .secondaryText()
                Spacer(minLength: DS.Space.stack)
                Button(L.t("Show Only Your Connections")) { access.disable() }
                    .buttonStyle(.borderless)
                    .font(DS.Typo.caption)

            case .authenticating:
                ProgressView()
                    .controlSize(.small)
                Text(L.t("Authenticating…"))
                    .font(DS.Typo.caption)
                    .secondaryText()
                Spacer(minLength: 0)

            case .off:
                Text(L.t("Only your own connections are shown."))
                    .font(DS.Typo.caption)
                    .secondaryText()
                    .lineLimit(1)
                Spacer(minLength: DS.Space.stack)
                Button(L.t("Show All Connections")) { access.enable() }
                    .glassProminentButton()
                    .controlSize(.small)
                    .font(DS.Typo.caption)

            case .failed(let message):
                Text(message)
                    .font(DS.Typo.caption)
                    .secondaryText()
                    .lineLimit(1)
                Spacer(minLength: DS.Space.stack)
                Button(L.t("Show All Connections")) { access.enable() }
                    .glassProminentButton()
                    .controlSize(.small)
                    .font(DS.Typo.caption)

            case .needsSetup:
                Text(L.t("Touch ID for Administrator Access"))
                    .font(DS.Typo.caption)
                    .secondaryText()
                    .lineLimit(1)
                Spacer(minLength: DS.Space.stack)
                SettingsLink {
                    Text(L.t("Settings"))
                        .font(DS.Typo.caption)
                }
                .buttonStyle(.borderless)
            }
        }
        .frame(height: 24)
        .animation(DS.Motion.quick, value: access.state)
    }
}