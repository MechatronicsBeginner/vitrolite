// The small part of AppIntents the widget uses. Source: developer.apple.com/documentation/appintents
@_exported import Foundation
public protocol AppIntent { static var title: LocalizedStringResource { get }; init() }
public protocol WidgetConfigurationIntent: AppIntent {}
public struct IntentDescription { public init(_ s: LocalizedStringResource) {} }
public struct LocalizedStringResource: ExpressibleByStringInterpolation { public init(stringLiteral: String) {} }
@propertyWrapper public struct IntentParameter<T> {
  public init(title: LocalizedStringResource) where T: ExpressibleByNilLiteral {}; public init(title: LocalizedStringResource, default: T) {}
  public var wrappedValue: T { get { fatalError() } set {} } }
public extension AppIntent { typealias Parameter<T> = IntentParameter<T> }
public struct TypeDisplayRepresentation: ExpressibleByStringLiteral { public init(stringLiteral: String) {} }
public struct DisplayRepresentation { public init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil) {} }
public protocol AppEntity: Identifiable { associatedtype Query: EntityQuery; static var defaultQuery: Query { get }; static var typeDisplayRepresentation: TypeDisplayRepresentation { get }; var displayRepresentation: DisplayRepresentation { get } }
public protocol EntityQuery { associatedtype Entity: AppEntity; init(); func entities(for ids: [Entity.ID]) async throws -> [Entity]; func suggestedEntities() async throws -> [Entity]; func defaultResult() async -> Entity? }
public protocol EntityStringQuery: EntityQuery { func entities(matching string: String) async throws -> [Entity] }
