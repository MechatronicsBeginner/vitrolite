@_exported import Foundation
@_exported import Observation
@_exported import UIKit
@MainActor @preconcurrency public protocol View { associatedtype Body: View; @ViewBuilder @MainActor @preconcurrency var body: Body { get } }
extension Never: View { public var body: Never { fatalError() } }
public protocol Prim: View where Body == Never {}
public extension Prim { var body: Never { fatalError() } }
public struct EmptyView: Prim { public init() {} }
public struct Two<each T: View>: Prim { init(_ t: repeat each T) {} }
public struct Either<A: View, B: View>: Prim {}
extension Optional: View where Wrapped: View { public var body: Never { fatalError() } }
@resultBuilder public enum ViewBuilder { public static func buildBlock() -> EmptyView { .init() }; public static func buildExpression<C: View>(_ c: C) -> C { c }; public static func buildBlock<C: View>(_ c: C) -> C { c }; @_disfavoredOverload @MainActor public static func buildBlock<each C: View>(_ c: repeat each C) -> Two<repeat each C> { Two(repeat each c) }
  public static func buildIf<C: View>(_ c: C?) -> C? { c }; public static func buildEither<A: View, B: View>(first: A) -> Either<A, B> { fatalError() }; public static func buildEither<A: View, B: View>(second: B) -> Either<A, B> { fatalError() }; public static func buildLimitedAvailability<C: View>(_ c: C) -> C { c } }
public struct Mod: Prim { public init() {} }
// state
@propertyWrapper public struct State<T> { public init(wrappedValue: T) {}; public var wrappedValue: T { get { fatalError() } nonmutating set {} }; public var projectedValue: Binding<T> { fatalError() } }
public extension State where T: ExpressibleByNilLiteral { init() { self.init(wrappedValue: nil) } }
@propertyWrapper @dynamicMemberLookup public struct Binding<T> { public init(get: @escaping () -> T, set: @escaping (T) -> Void) {}; public var wrappedValue: T { get { fatalError() } nonmutating set {} }; public var projectedValue: Binding<T> { self }; public subscript<U>(dynamicMember k: WritableKeyPath<T, U>) -> Binding<U> { fatalError() } }
@propertyWrapper @dynamicMemberLookup public struct Bindable<T: AnyObject> { public init(wrappedValue: T) {}; public var wrappedValue: T { fatalError() }; public var projectedValue: Bindable<T> { self }; public subscript<U>(dynamicMember k: ReferenceWritableKeyPath<T, U>) -> Binding<U> { fatalError() } }
@propertyWrapper public struct ScaledMetric<T: BinaryFloatingPoint> { public init(wrappedValue: T) {}; public var wrappedValue: T { fatalError() } }
public struct EnvironmentValues { public var scenePhase: ScenePhase { .active }; public var dismiss: DismissAction { .init() }; public var colorScheme: ColorScheme { .dark }; public var accessibilityReduceMotion: Bool { false }; public var dynamicTypeSize: DynamicTypeSize { .large }; public var timeZone: TimeZone { get { .current } set {} } }; public enum DynamicTypeSize: Int, Comparable { case large, xLarge, xxxLarge; public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }; public var isAccessibilitySize: Bool { false } }; public enum ColorScheme { case dark, light }
public enum ScenePhase { case active, inactive, background }
@MainActor public struct DismissAction { nonisolated init() {}; public func callAsFunction() {} }
@propertyWrapper public struct Environment<T> { public init(_ k: KeyPath<EnvironmentValues, T>) {}; public init(_ t: T.Type) where T: AnyObject, T: Observable {}; public var wrappedValue: T { fatalError() } }
// styles
public protocol ShapeStyle {}
public struct AnyS: ShapeStyle { public func opacity(_ d: Double) -> AnyS { self } }
public struct Color: ShapeStyle, Prim, Hashable { public init(uiColor: UIColor) {}; public static let white = Color(uiColor: .white), black = white, clear = white, primary = white, secondary = white, accentColor = white, gray = white; public func opacity(_ d: Double) -> Color { self } }
public struct Hier: ShapeStyle {}; public struct Material: ShapeStyle {}
public extension ShapeStyle where Self == Color { static var white: Color { .white }; static var black: Color { .black }; static var clear: Color { .clear } }
public extension ShapeStyle where Self == Hier { static var primary: Hier { .init() }; static var secondary: Hier { .init() } }
public extension ShapeStyle where Self == Material { static var regularMaterial: Material { .init() } }
public struct UnitPoint { public static let top = Self(), center = Self(), bottom = Self() }
public struct LinearGradient: ShapeStyle, Prim { public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {} }
public struct StrokeStyle { public init(lineWidth: CGFloat = 1, dash: [CGFloat] = []) {} }
public protocol Shape: View {}
public struct ShapeView: Shape, Prim { public func stroke<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> ShapeView { self } }
public extension Shape { func fill<S: ShapeStyle>(_ s: S) -> ShapeView { ShapeView() }; func stroke<S: ShapeStyle>(_ s: S, lineWidth: CGFloat = 1) -> ShapeView { ShapeView() }; func strokeBorder<S: ShapeStyle>(_ s: S, style: StrokeStyle) -> ShapeView { ShapeView() } }
public struct Circle: Shape, Prim { public init() {} }; public struct Capsule: Shape, Prim { public init() {} }; public struct Rectangle: Shape, Prim { public init() {} }; public struct RoundedRectangle: Shape, Prim { public init(cornerRadius: CGFloat) {} }
public struct Path { public init(_ r: CGRect) {} }
public struct GraphicsContext { public struct Shading { public static func color(_ c: Color) -> Shading { .init() } }; public func fill(_ p: Path, with: Shading) {} }
public struct Canvas: Prim { public init(_ r: @escaping (inout GraphicsContext, CGSize) -> Void) {} }
public struct Font { public struct Weight { public static let bold = Self(), heavy = Self(), semibold = Self() }; public static let title = Self(), title3 = title, largeTitle = title, headline = title, subheadline = title, footnote = title, body = title, caption = title, caption2 = title; public func weight(_ w: Weight) -> Font { self }; public func bold() -> Font { self }; public static func system(size: CGFloat, weight: Weight? = nil) -> Font { title } }
public struct RedactionReasons: OptionSet { public init(rawValue: Int) { self.rawValue = rawValue }; public let rawValue: Int; public static let placeholder = Self(rawValue: 1) }
public struct Alignment { public static let leading = Self(), top = Self(), topLeading = Self(), bottom = Self(), bottomTrailing = Self(), topTrailing = Self(), center = Self() }
public struct HorizontalAlignment { public static let leading = Self(), center = Self(), trailing = Self() }
public struct VerticalAlignment { public static let top = Self(), center = Self(), firstTextBaseline = Self() }
public struct Edge { public struct Set: OptionSet { public init(rawValue: Int) { self.rawValue = rawValue }; public let rawValue: Int; public static let all = Set(rawValue: 15), top = Set(rawValue: 1), bottom = Set(rawValue: 2), leading = Set(rawValue: 4), trailing = Set(rawValue: 8), horizontal = Set(rawValue: 12), vertical = Set(rawValue: 3) } }
public enum Visibility { case visible, hidden }
public enum TextAlignment { case leading }; 
public struct AccessibilityTraits: OptionSet { public init(rawValue: Int) { self.rawValue = rawValue }; public let rawValue: Int; public static let isHeader = Self(rawValue: 1), isSelected = Self(rawValue: 2) }
public enum AccessibilityChildBehavior { case combine, ignore }
public struct Animation { public static func linear(duration: Double) -> Animation { .init() } }
public struct PresentationDetent: Hashable { public static let large = Self(), medium = Self(); public static func fraction(_ f: CGFloat) -> Self { large } }
public struct PresentationBackgroundInteraction { public static func enabled(upThrough: PresentationDetent) -> Self { .init() } }
// controls
public struct Text: Prim { public init<S: StringProtocol>(_ s: S) {}; public func font(_ f: Font?) -> Text { self }; public func monospacedDigit() -> Text { self }; public func fontWeight(_ w: Font.Weight?) -> Text { self } }
public struct Image: Prim { public init(systemName: String) {} }
public struct Label<A: View, B: View>: Prim { public init<S: StringProtocol>(_ s: S, systemImage: String) where A == Text, B == Image {} }
public struct Spacer: Prim { public init(minLength: CGFloat? = nil) {} }; public struct Divider: Prim { public init() {} }; public struct ProgressView: Prim { public init() {} }
public struct HStack<C: View>: Prim { public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
public struct VStack<C: View>: Prim { public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) {} }
public struct ZStack<C: View>: Prim { public init(alignment: Alignment = .center, @ViewBuilder content: () -> C) {} }
public struct ViewThatFits<C: View>: Prim { public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> C) {} }
public struct Group<C: View>: Prim { public init(@ViewBuilder content: () -> C) {} }
public struct ScrollView<C: View>: Prim { public init(_ axes: Axis.Set = .vertical, @ViewBuilder content: () -> C) {} }
public enum Axis { public struct Set: OptionSet { public init(rawValue: Int) { self.rawValue = rawValue }; public let rawValue: Int; public static let horizontal = Set(rawValue: 1), vertical = Set(rawValue: 2) } }
public struct ScrollIndicatorVisibility { public static let hidden = Self() }
public struct ToolbarPlacement { public static let tabBar = Self() }
public struct Glass { public static let regular = Self(); public func interactive(_ b: Bool = true) -> Glass { self } }
public struct NavigationStack<C: View>: Prim { public init(@ViewBuilder root: () -> C) {} }
public struct TabView<S: Hashable, C: View>: Prim { public init(selection: Binding<S>?, @ViewBuilder content: () -> C) {} }
public struct ForEach<D: RandomAccessCollection, ID: Hashable, C: View>: Prim { public init(_ d: D, id: KeyPath<D.Element, ID>, @ViewBuilder content: @escaping (D.Element) -> C) {}; public init(_ d: D, @ViewBuilder content: @escaping (D.Element) -> C) where D.Element: Identifiable, ID == D.Element.ID {} }
extension ForEach { public func onDelete(perform action: ((IndexSet) -> Void)?) -> some View { self } }
public struct List<C: View>: Prim { public init(@ViewBuilder content: () -> C) {}
  public init<D: RandomAccessCollection, ID: Hashable, R: View>(_ d: D, id: KeyPath<D.Element, ID>, @ViewBuilder rowContent: @escaping (D.Element) -> R) where C == ForEach<D, ID, R> {}
  public init<D: RandomAccessCollection, R: View>(_ d: D, @ViewBuilder rowContent: @escaping (D.Element) -> R) where D.Element: Identifiable, C == ForEach<D, D.Element.ID, R> {} }
public struct Section<H: View, C: View, F: View>: Prim { public init(@ViewBuilder content: () -> C) where H == EmptyView, F == EmptyView {}; public init<S: StringProtocol>(_ s: S, @ViewBuilder content: () -> C) where H == Text, F == EmptyView {}; public init(@ViewBuilder content: () -> C, @ViewBuilder header: () -> H) where F == EmptyView {}; public init(@ViewBuilder content: () -> C, @ViewBuilder footer: () -> F) where H == EmptyView {}; public init(@ViewBuilder content: () -> C, @ViewBuilder header: () -> H, @ViewBuilder footer: () -> F) {} }
public struct Button<L: View>: Prim { public init(action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> L) {}; public init<S: StringProtocol>(_ s: S, action: @escaping @MainActor () -> Void) where L == Text {}; public init<S: StringProtocol>(_ s: S, systemImage: String, action: @escaping @MainActor () -> Void) where L == Label<Text, Image> {} }
public struct Toggle<L: View>: Prim { public init<S: StringProtocol>(_ s: S, isOn: Binding<Bool>) where L == Text {}; public init<S: StringProtocol>(_ s: S, systemImage: String, isOn: Binding<Bool>) where L == Label<Text, Image> {} }
public struct Picker<V: Hashable, C: View>: Prim { public init<S: StringProtocol>(_ s: S, selection: Binding<V>, @ViewBuilder content: () -> C) {} }
public struct Menu<L: View, C: View>: Prim { public init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {} }
public struct NavigationLink<L: View, D: View>: Prim { public init<P: Hashable>(value: P?, @ViewBuilder label: () -> L) where D == Never {}; public init(@ViewBuilder destination: () -> D, @ViewBuilder label: () -> L) {} }
public struct LabeledContent<L: View, C: View>: Prim { public init<S: StringProtocol>(_ s: S, @ViewBuilder content: () -> C) where L == Text {}; public init(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L) {} }
public struct ContentUnavailableView<D: View>: Prim { public init<S: StringProtocol>(_ s: S, systemImage: String, description: Text? = nil) where D == EmptyView {} }
public extension ContentUnavailableView where D == EmptyView { static func search(text: String) -> Self { fatalError() } }
public struct GeometryProxy { public var size: CGSize { .zero } }
public struct GeometryReader<C: View>: Prim { public init(@ViewBuilder content: @escaping (GeometryProxy) -> C) {} }
public protocol TimelineSchedule {}; public struct PeriodicTimelineSchedule: TimelineSchedule {}
public extension TimelineSchedule where Self == PeriodicTimelineSchedule { static func periodic(from: Date, by: TimeInterval) -> Self { .init() } }
public struct TLContext { public var date: Date { .init() } }
public struct TimelineView<S: TimelineSchedule, C: View>: Prim { public init(_ s: S, @ViewBuilder content: @escaping (TLContext) -> C) {} }
public protocol ToolbarContent {}; public struct ToolbarItemPlacement { public static let cancellationAction = Self(), confirmationAction = Self() }
public struct ToolbarItem<C: View>: ToolbarContent { public init(placement: ToolbarItemPlacement, @ViewBuilder content: () -> C) {} }
@resultBuilder public enum ToolbarBuilder { public static func buildBlock<T: ToolbarContent>(_ t: T) -> T { t }; public static func buildBlock<T: ToolbarContent, U: ToolbarContent>(_ t: T, _ u: U) -> T { t } }
public struct BStyle { }; public protocol PrimitiveButtonStyle {}; public struct BorderedButtonStyle: PrimitiveButtonStyle {}; public struct PlainButtonStyle: PrimitiveButtonStyle {}; public struct BorderlessButtonStyle: PrimitiveButtonStyle {}; public extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { static var borderless: Self { .init() } }
public extension PrimitiveButtonStyle where Self == BorderedButtonStyle { static var bordered: Self { .init() } }; public extension PrimitiveButtonStyle where Self == PlainButtonStyle { static var plain: Self { .init() } }
public protocol PickerStyle {}; public struct SegmentedPickerStyle: PickerStyle {}; public extension PickerStyle where Self == SegmentedPickerStyle { static var segmented: Self { .init() } }
public protocol ListStyle {}; public struct PlainListStyle: ListStyle {}; public extension ListStyle where Self == PlainListStyle { static var plain: Self { .init() } }
public struct NavigationBarItem { public enum TitleDisplayMode { case inline, large } }
public struct SearchFieldPlacement { public enum NavigationBarDrawerDisplayMode { case always, automatic }; public static func navigationBarDrawer(displayMode: NavigationBarDrawerDisplayMode) -> Self { .init() } }
public extension View {
  func redacted(reason: RedactionReasons) -> some View { Mod() }; func onOpenURL(perform: @escaping (URL) -> Void) -> some View { Mod() }
  func frame(minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil, maxHeight: CGFloat?, alignment: Alignment = .center) -> some View { Mod() }
  func dynamicTypeSize(_ r: PartialRangeThrough<DynamicTypeSize>) -> some View { Mod() }; func scrollIndicators(_ v: ScrollIndicatorVisibility) -> some View { Mod() }; func toolbarBackground(_ v: Visibility, for: ToolbarPlacement...) -> some View { Mod() }
  func glassEffect<S: Shape>(_ g: Glass = .regular, in s: S) -> some View { Mod() }; func frame(maxWidth: CGFloat?, minHeight: CGFloat?, alignment: Alignment) -> some View { Mod() }; func frame(minWidth: CGFloat? = nil, minHeight: CGFloat?, alignment: Alignment = .center) -> some View { Mod() }
  func tint(_ c: Color?) -> some View { Mod() }; func environment<T: AnyObject & Observable>(_ t: T?) -> some View { Mod() }
  func task(_ a: @escaping @MainActor @Sendable () async -> Void) -> some View { Mod() }; func task<T: Equatable>(id: T, _ a: @escaping @MainActor @Sendable () async -> Void) -> some View { Mod() }
  func tabItem<V: View>(@ViewBuilder _ l: () -> V) -> some View { Mod() }; func tag<V: Hashable>(_ v: V) -> some View { Mod() }
  func id<ID: Hashable>(_ id: ID) -> some View { Mod() }
  func foregroundStyle<S: ShapeStyle>(_ s: S) -> some View { Mod() }; func font(_ f: Font?) -> some View { Mod() }; func monospacedDigit() -> some View { Mod() }; func fontWeight(_ w: Font.Weight?) -> some View { Mod() }
  func padding(_ l: CGFloat) -> some View { Mod() }; func padding(_ e: Edge.Set = .all, _ l: CGFloat? = nil) -> some View { Mod() }; func ignoresSafeArea(edges: Edge.Set = .all) -> some View { Mod() }
  func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View { Mod() }; func frame(minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, alignment: Alignment = .center) -> some View { Mod() }
  func background<S: ShapeStyle, T: Shape>(_ s: S, in t: T) -> some View { Mod() }; func background<V: View>(@ViewBuilder content: () -> V) -> some View { Mod() }; func overlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { Mod() }
  func accessibilityLabel<S: StringProtocol>(_ s: S) -> some View { Mod() }; func accessibilityHint<S: StringProtocol>(_ s: S) -> some View { Mod() }; func accessibilityHidden(_ b: Bool) -> some View { Mod() }; func accessibilityElement(children: AccessibilityChildBehavior) -> some View { Mod() }; func accessibilityAddTraits(_ t: AccessibilityTraits) -> some View { Mod() }
  func fixedSize() -> some View { Mod() }; func fixedSize(horizontal: Bool, vertical: Bool) -> some View { Mod() }; func offset(x: CGFloat = 0, y: CGFloat = 0) -> some View { Mod() }; func animation<V: Equatable>(_ a: Animation?, value: V) -> some View { Mod() }; func allowsHitTesting(_ b: Bool) -> some View { Mod() }; func contentShape<S: Shape>(_ s: S) -> some View { Mod() }; func shadow(color: Color, radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View { Mod() }
  func buttonStyle<S: PrimitiveButtonStyle>(_ s: S) -> some View { Mod() }; func pickerStyle<S: PickerStyle>(_ s: S) -> some View { Mod() }; func listStyle<S: ListStyle>(_ s: S) -> some View { Mod() }; func listRowSeparator(_ v: Visibility) -> some View { Mod() }; func textCase(_ c: Int?) -> some View { Mod() }
  func multilineTextAlignment(_ a: TextAlignment) -> some View { Mod() }; func lineLimit(_ n: Int?) -> some View { Mod() }; func minimumScaleFactor(_ f: CGFloat) -> some View { Mod() }
  func navigationTitle<S: StringProtocol>(_ s: S) -> some View { Mod() }; func navigationBarTitleDisplayMode(_ m: NavigationBarItem.TitleDisplayMode) -> some View { Mod() }; func navigationDestination<D: Hashable, C: View>(for: D.Type, @ViewBuilder destination: @escaping (D) -> C) -> some View { Mod() }
  func toolbar<C: ToolbarContent>(@ToolbarBuilder content: () -> C) -> some View { Mod() }; func toolbar<C: View>(@ViewBuilder content: () -> C) -> some View { Mod() }; func searchable<S: StringProtocol>(text: Binding<String>, placement: SearchFieldPlacement, prompt: S) -> some View { Mod() }; func refreshable(action: @escaping @Sendable () async -> Void) -> some View { Mod() }
  func sheet<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> C) -> some View { Mod() }; func sheet<I: Identifiable, C: View>(item: Binding<I?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (I) -> C) -> some View { Mod() }
  func presentationDetents(_ d: Set<PresentationDetent>) -> some View { Mod() }; func presentationBackgroundInteraction(_ i: PresentationBackgroundInteraction) -> some View { Mod() }; func presentationDragIndicator(_ v: Visibility) -> some View { Mod() }
}
@MainActor public protocol Scene {}; public struct WindowGroup<C: View>: Scene { public init(@ViewBuilder content: () -> C) {} }
@MainActor public protocol App { associatedtype Body: Scene; var body: Body { get }; init() }; public extension App { static func main() {} }
@MainActor public struct RepContext<R: UIViewRepresentable> { public var coordinator: R.Coordinator { fatalError() } }
@MainActor public protocol UIViewRepresentable: Prim { associatedtype UIViewType: UIView; associatedtype Coordinator; func makeUIView(context: Context) -> UIViewType; func updateUIView(_ v: UIViewType, context: Context); func makeCoordinator() -> Coordinator; static func dismantleUIView(_ v: UIViewType, coordinator: Coordinator) }
public extension UIViewRepresentable { typealias Context = RepContext<Self> }
public struct Link<L: View>: Prim { public init<S: StringProtocol>(_ s: S, destination: URL) where L == Text {} }
// line alerts
public extension Toggle { init(isOn: Binding<Bool>, @ViewBuilder label: () -> L) { fatalError() } }
public struct DatePickerComponents: OptionSet, Sendable { public init(rawValue: UInt) { self.rawValue = rawValue }; public let rawValue: UInt; public static let hourAndMinute = Self(rawValue: 1), date = Self(rawValue: 2) }
public struct DatePicker<L: View>: Prim { public init<S: StringProtocol>(_ s: S, selection: Binding<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) where L == Text {} }
public extension View {
  func badge(_ count: Int) -> some View { Mod() }; func environment<V>(_ k: WritableKeyPath<EnvironmentValues, V>, _ v: V) -> some View { Mod() }
  func navigationDestination<V: View>(isPresented: Binding<Bool>, @ViewBuilder destination: () -> V) -> some View { Mod() }
  func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View { Mod() }
}
public struct BackgroundTask<Request, Response>: Sendable {}
public extension BackgroundTask where Request == Void, Response == Void { static func appRefresh(_ identifier: String) -> BackgroundTask<Void, Void> { .init() } }
struct SceneMod: Scene {}
public extension Scene { func backgroundTask<D: Sendable, R: Sendable>(_ task: BackgroundTask<D, R>, action: @escaping @Sendable (D) async -> R) -> some Scene { SceneMod() } }
// the trip on the map
public extension View {
  func onGeometryChange<T: Equatable & Sendable>(for type: T.Type, of transform: @escaping @Sendable (GeometryProxy) -> T, action: @escaping (T) -> Void) -> some View { Mod() }
  func gesture<G: Gesture>(_ g: G) -> some View { Mod() }
}
@MainActor public protocol Gesture<Value> { associatedtype Value }
public struct Ended<V>: Gesture { public typealias Value = V }
public extension Gesture { func onEnded(_ action: @escaping (Value) -> Void) -> Ended<Value> { .init() } }
public struct DragGesture: Gesture { public struct Value { public var translation: CGSize { .zero } }; public init(minimumDistance: CGFloat = 10) {} }
public func withAnimation<R>(_ a: Animation?, _ body: () throws -> R) rethrows -> R { try body() }
public extension Animation { static var snappy: Animation { .init() } }
// trip planning
@preconcurrency public protocol Layout: Sendable { associatedtype Cache = Void; typealias Subviews = LayoutSubviews; func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize; func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) }
public extension Layout { @MainActor func callAsFunction<V: View>(@ViewBuilder _ content: () -> V) -> some View { Mod() } }
public struct LayoutSubview { public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { .zero }; public func place(at position: CGPoint, anchor: UnitPoint = .top, proposal: ProposedViewSize) {} }
public struct LayoutSubviews: RandomAccessCollection { public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> LayoutSubview { .init() } }
public struct ProposedViewSize { public var width: CGFloat?, height: CGFloat?; public static let unspecified = Self() }
public struct ScrollEdgeEffectStyle { public static var hard: Self { .init() } }
public struct ButtonBorderShape { public static let capsule = Self() }
public protocol ToggleStyle {}; public struct ButtonToggleStyle: ToggleStyle {}; public extension ToggleStyle where Self == ButtonToggleStyle { static var button: Self { .init() } }
public protocol DatePickerStyle {}; public struct WheelDatePickerStyle: DatePickerStyle {}; public extension DatePickerStyle where Self == WheelDatePickerStyle { static var wheel: Self { .init() } }
public extension View {
  func scrollEdgeEffectStyle(_ style: ScrollEdgeEffectStyle?, for edges: Edge.Set) -> some View { Mod() }
  func buttonBorderShape(_ s: ButtonBorderShape) -> some View { Mod() }; func toggleStyle<S: ToggleStyle>(_ s: S) -> some View { Mod() }; func datePickerStyle<S: DatePickerStyle>(_ s: S) -> some View { Mod() }; func labelsHidden() -> some View { Mod() }
}
public extension View { func presentationBackground<S: ShapeStyle>(_ style: S) -> some View { Mod() } }
public extension View { func scrollIndicatorsFlash(onAppear: Bool) -> some View { Mod() } }
public extension View { func accessibilityRepresentation<V: View>(@ViewBuilder representation: () -> V) -> some View { Mod() } }
