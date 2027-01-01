@_exported import Foundation
public class UIColor: NSObject, @unchecked Sendable { public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}
  public static let white = UIColor(red:0,green:0,blue:0,alpha:0), black = white, gray = white, clear = white, systemBackground = white, systemGray = white, tertiarySystemFill = white, systemGroupedBackground = white
  public init(dynamicProvider: @escaping (UITraitCollection) -> UIColor) {}
  public func setFill() {}; public func setStroke() {} }
public class UIFont: NSObject { public struct Weight { public static let bold = Weight(), semibold = Weight() }; public class func systemFont(ofSize: CGFloat, weight: Weight) -> UIFont { fatalError() } }
public extension NSAttributedString.Key { static let font = Self("f"), strokeColor = Self("s"), strokeWidth = Self("w"), foregroundColor = Self("c") }
public extension NSString { func size(withAttributes: [NSAttributedString.Key: Any]? = nil) -> CGSize { .zero }; func draw(at: CGPoint, withAttributes: [NSAttributedString.Key: Any]? = nil) {} }
public class UIImage: NSObject { public class Configuration: NSObject {}; public enum SymbolWeight { case semibold, bold }; public enum RenderingMode { case alwaysOriginal }
  public class SymbolConfiguration: Configuration { public convenience init(pointSize: CGFloat, weight: SymbolWeight) { self.init() } }
  public override init() {}; public init?(systemName: String, withConfiguration: Configuration?) {}; public var size: CGSize { .zero }
  public func withTintColor(_ c: UIColor, renderingMode: RenderingMode) -> UIImage { self }; public func draw(at: CGPoint) {} }
public class CGContext { public func translateBy(x: CGFloat, y: CGFloat) {}; public func rotate(by: CGFloat) {}; public func scaleBy(x: CGFloat, y: CGFloat) {}; public func saveGState() {}; public func restoreGState() {} }
public class UIGraphicsImageRendererContext { public var cgContext: CGContext { fatalError() } }
public class UIGraphicsImageRenderer { public init(size: CGSize) {}; public func image(actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage { fatalError() } }
public enum CGLineJoin { case round, miter }; public enum CGLineCap { case round, butt }
public class UIBezierPath { public init() {}; public init(ovalIn: CGRect) {}; public init(roundedRect: CGRect, cornerRadius: CGFloat) {}; public var lineWidth: CGFloat = 1; public var lineJoinStyle = CGLineJoin.round
  public func fill() {}; public func stroke() {}; public func move(to: CGPoint) {}; public func addLine(to: CGPoint) {}; public func addQuadCurve(to: CGPoint, controlPoint: CGPoint) {}; public func close() {} }
public enum UIUserInterfaceStyle { case dark, light, unspecified }
public class UITraitCollection { public var userInterfaceStyle: UIUserInterfaceStyle { .dark } }
public struct UIEdgeInsets { public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {} }
@MainActor public enum UIAccessibility { public static var isReduceMotionEnabled: Bool { false } }
@MainActor open class UIView: NSObject { public nonisolated override init() {}; public var bounds: CGRect { .zero }; public var layoutMargins: UIEdgeInsets { get { fatalError() } set {} }; public var window: UIView? { nil }; public var traitCollection: UITraitCollection { fatalError() }; public func addGestureRecognizer(_ g: UIGestureRecognizer) {}
  public class func animate(withDuration: TimeInterval, animations: @escaping () -> Void) {}
  public var isAccessibilityElement: Bool { get { false } set {} }; public var accessibilityLabel: String? { get { nil } set {} } }
public struct Selector { public init(_ s: String) {} }
@MainActor public class UIGestureRecognizer: NSObject { public enum State { case began, changed, ended }; public var state: State { .began }; public weak var delegate: (any UIGestureRecognizerDelegate)?; public init(target: Any?, action: Selector?) {} }
public class UIPanGestureRecognizer: UIGestureRecognizer {}
@MainActor public protocol UIGestureRecognizerDelegate: NSObjectProtocol { func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool }
@MainActor public class UIApplication { public class var openSettingsURLString: String { "" }; public class var shared: UIApplication { fatalError() }; public var backgroundRefreshStatus: UIBackgroundRefreshStatus { .available } }
public enum UIBackgroundRefreshStatus: Int { case restricted, denied, available }
public extension UIColor { static var secondarySystemGroupedBackground: UIColor { .white } }
