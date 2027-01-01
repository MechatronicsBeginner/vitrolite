@_exported import UIKit
@_exported import CoreLocation
public struct MKMapPoint { public init(_ c: CLLocationCoordinate2D) {} }
public struct MKMapSize { public init(width: Double, height: Double) {} }
public struct MKMapRect { public init(origin: MKMapPoint, size: MKMapSize) {}; public static var null: MKMapRect { fatalError() }; public func union(_ r: MKMapRect) -> MKMapRect { r }; public func insetBy(dx: Double, dy: Double) -> MKMapRect { self }; public var width: Double { 0 }; public var height: Double { 0 }; public func contains(_ p: MKMapPoint) -> Bool { true } }
public struct MKCoordinateSpan { public var longitudeDelta: Double }
public struct MKCoordinateRegion { public var span: MKCoordinateSpan; public init(center: CLLocationCoordinate2D, latitudinalMeters: Double, longitudinalMeters: Double) { fatalError() } }
public protocol MKAnnotation: NSObjectProtocol { var coordinate: CLLocationCoordinate2D { get } }
public protocol MKOverlay: MKAnnotation {}
open class MKPolyline: NSObject, MKOverlay { open var coordinate: CLLocationCoordinate2D { fatalError() }; public override required init() {}; public convenience init(coordinates: UnsafePointer<CLLocationCoordinate2D>, count: Int) { self.init() } }
public class MKOverlayRenderer: NSObject { public init(overlay: any MKOverlay) {}; public var alpha: CGFloat = 1 }
public class MKPolylineRenderer: MKOverlayRenderer { public init(polyline: MKPolyline) { super.init(overlay: polyline) }; public var strokeColor: UIColor?; public var lineWidth: CGFloat = 1; public var lineCap = CGLineCap.round; public var lineJoin = CGLineJoin.round; public var lineDashPattern: [NSNumber]? }
public enum MKOverlayLevel { case aboveRoads, aboveLabels }
public class MKMapConfiguration: NSObject {}
public struct MKPointOfInterestFilter { public static let excludingAll = Self() }
public class MKStandardMapConfiguration: MKMapConfiguration { public enum ElevationStyle { case flat, realistic }; public enum EmphasisStyle { case `default`, muted }; public init(elevationStyle: ElevationStyle, emphasisStyle: EmphasisStyle) {}; public var pointOfInterestFilter: MKPointOfInterestFilter? }
public struct MKAnnotationViewZPriority { public init(rawValue: Float) {} }
public struct MKFeatureDisplayPriority { public static let required = Self() }
public class MKAnnotationView: UIView { public var image: UIImage?; public var centerOffset = CGPoint.zero; public var zPriority = MKAnnotationViewZPriority(rawValue: 0); public var displayPriority = MKFeatureDisplayPriority.required; public var canShowCallout = false }
@MainActor public protocol MKMapViewDelegate: NSObjectProtocol {
  func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer
  func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView?
  func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation)
  func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) }
public class MKMapView: UIView {
  public var preferredConfiguration = MKMapConfiguration(); public var isPitchEnabled = true, isRotateEnabled = true, showsCompass = true, showsUserLocation = false
  public weak var delegate: (any MKMapViewDelegate)?; public var region: MKCoordinateRegion { get { fatalError() } set {} }; public var visibleMapRect: MKMapRect { .null }; public var overlays: [any MKOverlay] { [] }
  public func register(_ c: AnyClass?, forAnnotationViewWithReuseIdentifier: String) {}; public func setVisibleMapRect(_ r: MKMapRect, edgePadding: UIEdgeInsets, animated: Bool) {}; public func setCenter(_ c: CLLocationCoordinate2D, animated: Bool) {}
  public func addOverlay(_ o: any MKOverlay, level: MKOverlayLevel) {}; public func removeOverlays(_ o: [any MKOverlay]) {}; public func addAnnotation(_ a: any MKAnnotation) {}; public func removeAnnotation(_ a: any MKAnnotation) {}; public func removeAnnotations(_ a: [any MKAnnotation]) {}
  public func view(for: any MKAnnotation) -> MKAnnotationView? { nil }; public func deselectAnnotation(_ a: (any MKAnnotation)?, animated: Bool) {}; public func dequeueReusableAnnotationView(withIdentifier: String, for: any MKAnnotation) -> MKAnnotationView { fatalError() } }
// address search
public protocol MKLocalSearchCompleterDelegate: NSObjectProtocol { func completerDidUpdateResults(_ completer: MKLocalSearchCompleter); func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) }
public class MKLocalSearchCompletion: NSObject { public var title: String { "" }; public var subtitle: String { "" } }
public class MKLocalSearchCompleter: NSObject {
  public struct ResultType: OptionSet, Sendable { public init(rawValue: UInt) { self.rawValue = rawValue }; public let rawValue: UInt; public static let address = Self(rawValue: 1), pointOfInterest = Self(rawValue: 2), query = Self(rawValue: 4) }
  public weak var delegate: (any MKLocalSearchCompleterDelegate)?; public var queryFragment = ""; public var region: MKCoordinateRegion { get { fatalError() } set {} }; public var resultTypes = ResultType.address; public var results: [MKLocalSearchCompletion] { [] }; public func cancel() {} }
public class MKPlacemark: NSObject { public var coordinate: CLLocationCoordinate2D { fatalError() } }
public class MKMapItem: NSObject { public var name: String?; public var placemark: MKPlacemark { fatalError() } }
public class MKLocalSearch: NSObject {
  public class Request: NSObject { public override init() {}; public init(completion: MKLocalSearchCompletion) {}; public var naturalLanguageQuery: String?; public var region: MKCoordinateRegion { get { fatalError() } set {} } }
  public class Response: NSObject { public var mapItems: [MKMapItem] { [] } }
  public init(request: Request) {}; public func start() async throws -> Response { fatalError() } }
