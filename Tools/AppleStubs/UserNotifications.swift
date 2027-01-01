@_exported import Foundation
public struct UNAuthorizationOptions: OptionSet, Sendable { public init(rawValue: UInt) { self.rawValue = rawValue }; public let rawValue: UInt; public static let badge = Self(rawValue: 1), sound = Self(rawValue: 2), alert = Self(rawValue: 4), provisional = Self(rawValue: 64) }
public struct UNNotificationPresentationOptions: OptionSet, Sendable { public init(rawValue: UInt) { self.rawValue = rawValue }; public let rawValue: UInt; public static let sound = Self(rawValue: 2), list = Self(rawValue: 8), banner = Self(rawValue: 16) }
public struct UNNotificationCategoryOptions: OptionSet, Sendable { public init(rawValue: UInt) { self.rawValue = rawValue }; public let rawValue: UInt }
public enum UNAuthorizationStatus: Int, Sendable { case notDetermined, denied, authorized, provisional, ephemeral }
public class UNNotificationSettings: NSObject, @unchecked Sendable { public var authorizationStatus: UNAuthorizationStatus { .denied } }
public class UNNotificationAction: NSObject {}
public class UNNotificationCategory: NSObject { public init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String], hiddenPreviewsBodyPlaceholder: String, options: UNNotificationCategoryOptions = []) {} }
public class UNNotificationSound: NSObject { public class var `default`: UNNotificationSound { fatalError() } }
public class UNNotificationContent: NSObject { public var title: String { get { "" } set {} }; public var body: String { get { "" } set {} }; public var categoryIdentifier: String { get { "" } set {} } }
public class UNMutableNotificationContent: UNNotificationContent { public override init() {}; public var sound: UNNotificationSound? }
public class UNNotificationTrigger: NSObject {}
public class UNTimeIntervalNotificationTrigger: UNNotificationTrigger { public init(timeInterval: TimeInterval, repeats: Bool) {} }
public class UNNotificationRequest: NSObject { public init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) {}; public var content: UNNotificationContent { fatalError() }; public var identifier: String { "" } }
public class UNNotification: NSObject, @unchecked Sendable { public var request: UNNotificationRequest { fatalError() }; public var date: Date { .init() } }
public class UNNotificationResponse: NSObject { public var notification: UNNotification { fatalError() } }
public protocol UNUserNotificationCenterDelegate: AnyObject {}
public class UNUserNotificationCenter: NSObject { public class func current() -> UNUserNotificationCenter { fatalError() }; public weak var delegate: (any UNUserNotificationCenterDelegate)?
  public func setNotificationCategories(_ c: Set<UNNotificationCategory>) {}; public func requestAuthorization(options: UNAuthorizationOptions = []) async throws -> Bool { false }
  public func notificationSettings() async -> UNNotificationSettings { fatalError() }; public func add(_ r: UNNotificationRequest) async throws {}
  public func deliveredNotifications() async -> [UNNotification] { [] }; public func pendingNotificationRequests() async -> [UNNotificationRequest] { [] }; public func removePendingNotificationRequests(withIdentifiers: [String]) {}; public func removeDeliveredNotifications(withIdentifiers: [String]) {} }
