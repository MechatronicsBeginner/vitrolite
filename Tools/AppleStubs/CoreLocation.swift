@_exported import Foundation
public struct CLLocationCoordinate2D { public var latitude: Double, longitude: Double; public init(latitude: Double, longitude: Double) { self.latitude = latitude; self.longitude = longitude } }
public final class CLLocation: Sendable { public var coordinate: CLLocationCoordinate2D { fatalError() } }
public enum CLAuthorizationStatus { case notDetermined, restricted, denied, authorizedAlways, authorizedWhenInUse }
public let kCLLocationAccuracyHundredMeters: Double = 100
public protocol CLLocationManagerDelegate: NSObjectProtocol {
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager)
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation])
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) }
public class CLLocationManager: NSObject { public weak var delegate: (any CLLocationManagerDelegate)?; public var desiredAccuracy = 0.0; public var authorizationStatus: CLAuthorizationStatus { .denied }; public func requestWhenInUseAuthorization() {}; public func requestLocation() {} }
