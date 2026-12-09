import ActivityKit
import CoreLocation
import SwiftUI
import WidgetKit

@main
struct SignierenWidgets: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        LockWidget()
        JobLiveActivity()
        if #available(iOS 18, *) { ResignControl() }
    }
}

@available(iOS 18, *)
struct ResignControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "resign") {
            ControlWidgetButton(action: ResignAllIntent()) { Label("Alles neu signieren", systemImage: "signature") }
        }
        .displayName("Alles neu signieren")
    }
}

struct Entry: TimelineEntry {
    var date: Date
    var info: WidgetInfo?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, info: WidgetInfo(days: 364, apps: 3, updates: 1, running: [], weather: .init(temp: 4, code: "Drizzle", high: 7, low: 0, rain: 80)))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(placeholder(in: context)) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            var path = "/api/widget"
            if let c = CLLocationManager().location?.coordinate { path += "?lat=\(c.latitude)&lon=\(c.longitude)" }
            let info = try? await Server.get(path, as: WidgetInfo.self)
            completion(Timeline(entries: [Entry(date: .now, info: info)], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }
}

struct StatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "status", provider: Provider()) { e in
            StatusView(info: e.info).containerBackground(Color(red: 0.11, green: 0.11, blue: 0.118), for: .widget)
        }
        .configurationDisplayName("Signieren")
        .description("Profil, Apps, Updates und Wetter.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock", provider: Provider()) { e in
            LockView(info: e.info).containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Signieren Sperrbildschirm")
        .description("Profil-Tage, Apps und Updates.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockView: View {
    var info: WidgetInfo?
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let days = info?.days ?? 0
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(min(max(days, 0), 365)), in: 0...365) {
                Image(systemName: "signature")
            } currentValueLabel: {
                Text(info?.days.map { "\($0)" } ?? "–")
            }.gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text("\(info?.days.map { "\($0)" } ?? "–") Tage Profil").font(.headline)
                Text("\(info?.apps ?? 0) Apps · \(info?.updates ?? 0) Updates")
                if let r = info?.running.first { Text("läuft: \(r)").lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        default:
            Text("Profil \(info?.days.map { "\($0)" } ?? "–") T · \(info?.updates ?? 0) Updates")
        }
    }
}

struct StatusView: View {
    var info: WidgetInfo?
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let i = info {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(i.days.map { "\($0)" } ?? "–").font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Tage Profil").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(i.apps) Apps · \(i.updates) Updates").font(.caption2)
                    if let r = i.running.first { Text("läuft: \(r)").font(.caption2).foregroundStyle(.green).lineLimit(1) }
                    HStack(spacing: 6) {
                        Button(intent: CheckUpdatesIntent()) { Image(systemName: "arrow.triangle.2.circlepath") }
                        Button(intent: ResignAllIntent()) { Image(systemName: "signature") }
                    }.font(.caption).tint(.white.opacity(0.25))
                }
                if family == .systemMedium, let w = i.weather {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Image(systemName: weatherSymbol(w.code)).symbolRenderingMode(.multicolor).font(.title)
                        Text("\(w.temp)°").font(.system(size: 34, weight: .bold, design: .rounded))
                        Text("\(w.low)° / \(w.high)° · \(w.rain) %").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("Apple Weather").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }.foregroundStyle(.white)
        } else {
            Text("Server nicht erreichbar").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct JobLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JobAttributes.self) { ctx in
            HStack(spacing: 12) {
                Image(systemName: icon(ctx.state.state)).font(.title2).foregroundStyle(color(ctx.state.state))
                VStack(alignment: .leading) {
                    Text(ctx.state.title).font(.headline).lineLimit(1)
                    Text(ctx.state.state).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding().foregroundStyle(.white).activityBackgroundTint(Color(red: 0.11, green: 0.11, blue: 0.118))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: icon(ctx.state.state)).foregroundStyle(color(ctx.state.state)) }
                DynamicIslandExpandedRegion(.center) { Text(ctx.state.title).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) { Text(ctx.state.state).font(.caption).foregroundStyle(.secondary) }
            } compactLeading: {
                Image(systemName: icon(ctx.state.state)).foregroundStyle(color(ctx.state.state))
            } compactTrailing: {
                Text(ctx.state.state).font(.caption2)
            } minimal: {
                Image(systemName: icon(ctx.state.state)).foregroundStyle(color(ctx.state.state))
            }
        }
    }

    private func icon(_ s: String) -> String { s == "läuft" ? "signature" : s == "fertig" ? "checkmark.circle.fill" : "exclamationmark.triangle.fill" }
    private func color(_ s: String) -> Color { s == "läuft" ? .white : s == "fertig" ? .green : .orange }
}
