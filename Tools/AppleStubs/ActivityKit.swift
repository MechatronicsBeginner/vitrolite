// The small part of ActivityKit the ride-along uses. Source: developer.apple.com/documentation/activitykit
@_exported import Foundation
public protocol ActivityAttributes: Codable { associatedtype ContentState: Codable, Hashable }
public struct ActivityContent<State: Codable & Hashable> { public init(state: State, staleDate: Date?, relevanceScore: Double = 0) {} }
extension ActivityContent: Sendable where State: Sendable {}
public struct ActivityAuthorizationInfo { public init() {}; public var areActivitiesEnabled: Bool { false } }
public struct ActivityUIDismissalPolicy: Sendable { public static let `default` = Self(), immediate = Self(); public static func after(_ d: Date) -> Self { .init() } }
public struct PushType: Sendable { public static let token = PushType() }
public class Activity<A: ActivityAttributes>: Identifiable, @unchecked Sendable {
  public typealias ContentState = A.ContentState
  public static var activities: [Activity<A>] { [] }
  public static func request(attributes: A, content: ActivityContent<A.ContentState>, pushType: PushType? = nil) throws -> Activity<A> { fatalError() }
  public func update(_ content: ActivityContent<A.ContentState>) async {}
  public func end(_ content: ActivityContent<A.ContentState>?, dismissalPolicy: ActivityUIDismissalPolicy = .default) async {}
}
