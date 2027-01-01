// The small part of WidgetKit the widget uses. Source: developer.apple.com/documentation/widgetkit
@_exported import SwiftUI
import AppIntents
public class WidgetCenter { public static var shared: WidgetCenter { fatalError() }; public func reloadAllTimelines() {} }
public enum WidgetFamily { case systemSmall, systemMedium, systemLarge, systemExtraLarge, accessoryCircular, accessoryRectangular, accessoryInline }
public struct WidgetRenderingMode: Equatable { public static let fullColor = Self(), accented = Self(), vibrant = Self() }
public extension EnvironmentValues { var widgetFamily: WidgetFamily { .systemSmall }; var widgetRenderingMode: WidgetRenderingMode { .fullColor } }
public protocol TimelineEntry { var date: Date { get } }
public struct TimelineReloadPolicy { public static func after(_ d: Date) -> Self { .init() } }
public struct Timeline<E: TimelineEntry> { public init(entries: [E], policy: TimelineReloadPolicy) {} }
public struct TimelineProviderContext {}
public protocol AppIntentTimelineProvider { associatedtype Entry: TimelineEntry; associatedtype Intent: WidgetConfigurationIntent; typealias Context = TimelineProviderContext
  func placeholder(in context: Context) -> Entry; func snapshot(for i: Intent, in context: Context) async -> Entry; func timeline(for i: Intent, in context: Context) async -> Timeline<Entry> }
@MainActor @preconcurrency public protocol WidgetConfiguration { associatedtype Body: WidgetConfiguration; var body: Body { get } }
extension Never: WidgetConfiguration {}
public struct AppIntentConfiguration<I: WidgetConfigurationIntent, C: View>: WidgetConfiguration { public init<P: AppIntentTimelineProvider>(kind: String, intent: I.Type = I.self, provider: P, @ViewBuilder content: @escaping (P.Entry) -> C) where P.Intent == I {}; public var body: Never { fatalError() } }
public struct WMod: WidgetConfiguration { public var body: Never { fatalError() } }
public extension WidgetConfiguration { func configurationDisplayName<S: StringProtocol>(_ s: S) -> some WidgetConfiguration { WMod() }; func description<S: StringProtocol>(_ s: S) -> some WidgetConfiguration { WMod() }; func supportedFamilies(_ f: [WidgetFamily]) -> some WidgetConfiguration { WMod() } }
@MainActor @preconcurrency public protocol Widget { associatedtype Body: WidgetConfiguration; var body: Body { get }; init() }
@MainActor @preconcurrency public protocol WidgetBundle { associatedtype Body: Widget; var body: Body { get }; init() }
public extension WidgetBundle { static func main() {} }
public struct ContainerBackgroundPlacement { public static let widget = Self() }
public extension View { func widgetAccentable(_ b: Bool = true) -> some View { Mod() }; func widgetURL(_ u: URL?) -> some View { Mod() }; func containerBackground<V: View>(for p: ContainerBackgroundPlacement, alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { Mod() } }
