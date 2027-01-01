// The small part of AppIntents the app and its widget use. Source: developer.apple.com/documentation/appintents
@_exported import Foundation
import CoreSpotlight
import SwiftUI
public protocol AppIntent { static var title: LocalizedStringResource { get }; init()
  associatedtype Result: IntentResult = EmptyResult; associatedtype SummaryContent: ParameterSummary = EmptySummary
  func perform() async throws -> Result; @ParameterSummaryBuilder<Self> static var parameterSummary: SummaryContent { get } }
public extension AppIntent where SummaryContent == EmptySummary { static var parameterSummary: EmptySummary { .init() } }
public protocol ToolIntent: AppIntent {}
public protocol LiveActivityIntent: AppIntent {}
public protocol OpenIntent: AppIntent { associatedtype Value; var target: Value { get set } }
// results
public protocol IntentResult {}; public protocol ProvidesDialog: IntentResult {}; public protocol ShowsSnippetView: IntentResult {}
public struct EmptyResult: IntentResult {}; public struct FullResult: ProvidesDialog, ShowsSnippetView {}
public extension IntentResult where Self == EmptyResult { static func result() -> EmptyResult { .init() } }
public extension IntentResult where Self == FullResult { static func result<V: View>(dialog: IntentDialog, view: V) -> FullResult { .init() } }
public struct IntentDialog: ExpressibleByStringInterpolation { public init(stringLiteral: String) {}; public init(full: LocalizedStringResource, supporting: LocalizedStringResource) {} }
// summaries
public protocol ParameterSummary {}; public struct EmptySummary: ParameterSummary { public init() {} }
@resultBuilder public enum ParameterSummaryBuilder<I: AppIntent> { public static func buildBlock<S: ParameterSummary>(_ s: S) -> S { s } }
@resultBuilder public enum ParameterListBuilder<I: AppIntent> { public static func buildExpression<V>(_ k: KeyPath<I, IntentParameter<V>>) -> Int { 0 }; public static func buildBlock(_ k: Int...) -> Int { 0 } }
public struct ParameterSummaryString<I: AppIntent>: ExpressibleByStringInterpolation { public init(stringLiteral: String) {}; public init(stringInterpolation: Words) {}
  public struct Words: StringInterpolationProtocol { public init(literalCapacity: Int, interpolationCount: Int) {}; public func appendLiteral(_ s: String) {}; public func appendInterpolation<V>(_ k: KeyPath<I, IntentParameter<V>>) {} } }
public struct IntentParameterSummary<I: AppIntent>: ParameterSummary { public init(_ s: ParameterSummaryString<I>) {}; public init(_ s: ParameterSummaryString<I>, @ParameterListBuilder<I> _ more: () -> Int) {} }
public extension AppIntent { typealias Summary = IntentParameterSummary<Self> }
// shortcuts
public enum AppShortcutPhraseToken { case applicationName }
public struct AppShortcutPhrase<I: AppIntent>: ExpressibleByStringInterpolation { public init(stringLiteral: String) {}; public init(stringInterpolation: Words) {}
  public struct Words: StringInterpolationProtocol { public init(literalCapacity: Int, interpolationCount: Int) {}; public func appendLiteral(_ s: String) {}; public func appendInterpolation(_ t: AppShortcutPhraseToken) {}; public func appendInterpolation<V>(_ k: KeyPath<I, IntentParameter<V>>) {} } }
public struct AppShortcut { public init<I: AppIntent>(intent: I, phrases: [AppShortcutPhrase<I>], shortTitle: LocalizedStringResource, systemImageName: String) {} }
@resultBuilder public enum AppShortcutsBuilder { public static func buildBlock(_ s: AppShortcut...) -> [AppShortcut] { s } }
public protocol AppShortcutsProvider { @AppShortcutsBuilder static var appShortcuts: [AppShortcut] { get } }
public extension AppShortcutsProvider { static func updateAppShortcutParameters() {} }
// donations and the index
public struct IntentDonationIdentifier {}
public struct IntentDonationManager { public static let shared = Self(); public func donate(intent: some AppIntent) -> IntentDonationIdentifier { .init() } }
public protocol IndexedEntity: AppEntity {}
public extension CSSearchableIndex { func indexAppEntities<E: IndexedEntity>(_ e: [E], priority: Int = 0) async throws {}; func deleteAppEntities<E: IndexedEntity>(identifiedBy ids: [E.ID], ofType: E.Type) async throws {} }
public protocol WidgetConfigurationIntent: AppIntent {}
public extension WidgetConfigurationIntent { func perform() async throws -> EmptyResult { .init() } }
public struct IntentDescription { public init(_ s: LocalizedStringResource) {} }
public struct LocalizedStringResource: ExpressibleByStringInterpolation { public init(stringLiteral: String) {} }
@propertyWrapper public final class IntentParameter<T> {
  public init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, requestValueDialog: IntentDialog? = nil) {}; public init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default: T) {}
  public var projectedValue: IntentParameter<T> { self }; public func needsValueError(_ d: IntentDialog? = nil) -> any Error { CancellationError() }
  public var wrappedValue: T { get { fatalError() } set {} } }
public extension AppIntent { typealias Parameter<T> = IntentParameter<T> }
public struct TypeDisplayRepresentation: ExpressibleByStringLiteral { public init(stringLiteral: String) {} }
public struct DisplayRepresentation { public init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil) {} }
public protocol AppEntity: Identifiable { associatedtype Query: EntityQuery; static var defaultQuery: Query { get }; static var typeDisplayRepresentation: TypeDisplayRepresentation { get }; var displayRepresentation: DisplayRepresentation { get } }
public protocol EntityQuery { associatedtype Entity: AppEntity; init(); func entities(for ids: [Entity.ID]) async throws -> [Entity]; func suggestedEntities() async throws -> [Entity]; func defaultResult() async -> Entity? }
public protocol EntityStringQuery: EntityQuery { func entities(matching string: String) async throws -> [Entity] }
public extension EntityQuery { func defaultResult() async -> Entity? { nil } }
