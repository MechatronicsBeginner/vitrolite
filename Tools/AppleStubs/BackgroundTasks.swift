@_exported import Foundation
public class BGTaskRequest: NSObject { public var identifier: String { "" }; public var earliestBeginDate: Date? }
public class BGAppRefreshTaskRequest: BGTaskRequest { public init(identifier: String) {} }
public class BGTaskScheduler: NSObject { public class var shared: BGTaskScheduler { fatalError() }; public func submit(_ r: BGTaskRequest) throws {}; public func cancel(taskRequestWithIdentifier: String) {} }
