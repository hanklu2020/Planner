import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

enum PlanDragNavigation: Equatable {
    case page(Int), calendar, month(Int), day(Date), scheduled
}

enum PlanDragMark: Equatable {
    case task(UUID, title: String, schedule: Schedule?)
    case end(Schedule?)
    case day(Date)
    case navigate(PlanDragNavigation)
}

struct PlanDragHover: Equatable {
    let mark: PlanDragMark
    let placement: PlanTaskPlacement
}

@MainActor
final class PlanDragPosition: ObservableObject {
    @Published var point: CGPoint = .zero
}

@MainActor
final class PlanDrag: ObservableObject {
    @Published private(set) var ids: Set<UUID> = []
    @Published private(set) var hover: PlanDragHover?
    let position = PlanDragPosition()
    private(set) var title = ""
    var isActive: Bool { !ids.isEmpty }

    var navigate: ((PlanDragNavigation) -> Void)?
    var drop: ((Set<UUID>, PlanTaskPlacement) -> Bool)?

    private let markers = NSHashTable<PlanDragMarker>.weakObjects()
    private weak var window: UIWindow?
    private weak var scrollView: UIScrollView?
    private lazy var gesture = PlanDragGesture(owner: self)
    private var presented = false
    private var scrollTimer: Timer?
    private var acceptsDrop = false
    private var primaryID: UUID?

    func setPresented(_ active: Bool) {
        presented = active
        gesture.isEnabled = active
        if !active { clear() }
    }

    func attach(to window: UIWindow?) {
        guard self.window !== window else { return }
        self.window?.removeGestureRecognizer(gesture)
        clear()
        self.window = window
        window?.addGestureRecognizer(gesture)
        gesture.isEnabled = presented
    }

    func add(_ marker: PlanDragMarker) { markers.add(marker) }
    func remove(_ marker: PlanDragMarker) { markers.remove(marker) }

    func canLift(at point: CGPoint) -> Bool {
        guard let mark = hit(at: point, padding: false)?.marker.mark, case .task = mark else { return false }
        return true
    }

    func lift(at point: CGPoint) -> Bool {
        guard let hit = hit(at: point, padding: false), let mark = hit.marker.mark,
              case .task(let id, let title, _) = mark else { return false }
        primaryID = id
        self.title = title
        scrollView = hit.marker.enclosingScrollView
        position.point = point
        ids = [id]
        acceptsDrop = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollAtEdge() }
        }
        scrollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        return true
    }

    func move(to point: CGPoint) {
        acceptsDrop = true
        position.point = point
        refreshHover(at: point)
    }

    func tap(at point: CGPoint) {
        guard let mark = hit(at: point, padding: true)?.marker.mark else { return }
        switch mark {
        case .task(let id, _, _):
            guard id != primaryID else { return }
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            refreshHover(at: position.point)
            UISelectionFeedbackGenerator().selectionChanged()
        case .day(let date):
            navigateDuringDrag(.day(date))
        case .navigate(let action):
            navigateDuringDrag(action)
        case .end:
            break
        }
    }

    func finish(at point: CGPoint) {
        let destination = acceptsDrop ? hoverAt(point)?.placement : nil
        let moving = ids
        clear()
        if let destination, drop?(moving, destination) == true {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    func clear() {
        scrollTimer?.invalidate()
        scrollTimer = nil
        scrollView = nil
        primaryID = nil
        acceptsDrop = false
        if !ids.isEmpty { ids = [] }
        if hover != nil { hover = nil }
    }

    private func navigateDuringDrag(_ action: PlanDragNavigation) {
        acceptsDrop = false
        if hover != nil { hover = nil }
        navigate?(action)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func refreshHover(at point: CGPoint) {
        let next = acceptsDrop ? hoverAt(point) : nil
        if hover != next { hover = next }
    }

    private func hoverAt(_ point: CGPoint) -> PlanDragHover? {
        guard let hit = hit(at: point, padding: true), let mark = hit.marker.mark else { return nil }
        let placement: PlanTaskPlacement
        switch mark {
        case .task(let id, _, let schedule):
            guard !ids.contains(id) else { return nil }
            placement = PlanTaskPlacement(schedule: schedule, position: point.y < hit.frame.midY ? .before(id) : .after(id))
        case .end(let schedule):
            placement = PlanTaskPlacement(schedule: schedule, position: .end)
        case .day(let date):
            placement = PlanTaskPlacement(schedule: Schedule(date), position: .end)
        case .navigate:
            return nil
        }
        return PlanDragHover(mark: mark, placement: placement)
    }

    private func hit(at point: CGPoint, padding: Bool) -> (marker: PlanDragMarker, frame: CGRect)? {
        guard let window else { return nil }
        var nearest: (marker: PlanDragMarker, frame: CGRect, distance: CGFloat)?
        for marker in markers.allObjects {
            guard marker.window === window, let mark = marker.mark else { continue }
            let frame = marker.convert(marker.bounds, to: window)
            guard !frame.isEmpty else { continue }
            var target = frame
            if padding, case .task = mark {
                target = frame.insetBy(dx: -42, dy: -2)
            }
            guard target.contains(point), marker.isVisible(at: point, in: window) else { continue }
            let distance = frame.contains(point) ? 0 : abs(frame.midY - point.y)
            if distance == 0 { return (marker, frame) }
            if distance < (nearest?.distance ?? .infinity) { nearest = (marker, frame, distance) }
        }
        return nearest.map { ($0.marker, $0.frame) }
    }

    private func scrollAtEdge() {
        guard acceptsDrop, let window, let scrollView, scrollView.window === window else { return }
        let frame = scrollView.convert(scrollView.bounds, to: window)
        let point = position.point
        let edge: CGFloat = 50
        guard frame.contains(point), frame.height > 2 * edge else { return }
        let up = max(0, edge - (point.y - frame.minY))
        let down = max(0, edge - (frame.maxY - point.y))
        guard up > 0 || down > 0 else { return }

        let inset = scrollView.adjustedContentInset
        let top = -inset.top
        let bottom = max(top, scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
        let previous = scrollView.contentOffset
        let next = min(bottom, max(top, previous.y + (down - up) * 0.16))
        guard next != previous.y else { return }
        scrollView.setContentOffset(CGPoint(x: previous.x, y: next), animated: false)
        refreshHover(at: point)
    }
}

// A window-scoped recognizer keeps tracking the first finger after its original list row disappears.
@MainActor
private final class PlanDragGesture: UIGestureRecognizer {
    private weak var owner: PlanDrag?
    private var primary: UITouch?
    private var secondary: UITouch?
    private var origin: CGPoint = .zero
    private var secondaryOrigin: CGPoint = .zero
    private var hold: Timer?

    init(owner: PlanDrag) {
        self.owner = owner
        super.init(target: nil, action: nil)
        cancelsTouchesInView = true
        delaysTouchesEnded = false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let owner, let view else { state = .failed; return }
        if state == .possible {
            guard primary == nil, touches.count == 1, let touch = touches.first else { state = .failed; return }
            origin = touch.location(in: view)
            guard owner.canLift(at: origin) else { state = .failed; return }
            primary = touch
            let timer = Timer(timeInterval: 0.31, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.beginDrag() }
            }
            hold = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if secondary == nil, let touch = touches.first(where: { $0 !== primary }) {
            secondary = touch
            secondaryOrigin = touch.location(in: view)
        }
    }

    private func beginDrag() {
        guard state == .possible, let owner, let primary, let view else { return }
        let point = primary.location(in: view)
        guard owner.lift(at: point) else { state = .failed; return }
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view else { return }
        if let primary, touches.contains(primary) {
            let point = primary.location(in: view)
            if state == .possible {
                if movedTooFar(from: origin, to: point) { state = .failed }
            } else {
                owner?.move(to: point)
                state = .changed
            }
        }
        if let secondary, touches.contains(secondary), movedTooFar(from: secondaryOrigin, to: secondary.location(in: view)) {
            self.secondary = nil
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let primary, touches.contains(primary) {
            if state == .possible { state = .failed }
            else {
                owner?.finish(at: primary.location(in: view))
                state = .ended
            }
        } else if let secondary, touches.contains(secondary) {
            let point = secondary.location(in: view)
            if !movedTooFar(from: secondaryOrigin, to: point) { owner?.tap(at: point) }
            self.secondary = nil
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let primary, touches.contains(primary) {
            owner?.clear()
            state = state == .possible ? .failed : .cancelled
        } else if let secondary, touches.contains(secondary) {
            self.secondary = nil
        }
    }

    override func reset() {
        super.reset()
        hold?.invalidate()
        hold = nil
        primary = nil
        secondary = nil
        owner?.clear()
    }

    private func movedTooFar(from start: CGPoint, to end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) > 9
    }
}

@MainActor
final class PlanDragMarker: UIView {
    weak var owner: PlanDrag?
    var mark: PlanDragMark?
    var isSurface = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if isSurface { owner?.attach(to: window) }
    }

    var enclosingScrollView: UIScrollView? {
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? UIScrollView { return scroll }
            ancestor = view.superview
        }
        return nil
    }

    func isVisible(at point: CGPoint, in window: UIWindow) -> Bool {
        var ancestor = superview
        while let view = ancestor, view !== window {
            if view.isHidden || view.alpha < 0.01 { return false }
            if view.clipsToBounds && !view.bounds.contains(view.convert(point, from: window)) { return false }
            ancestor = view.superview
        }
        return true
    }
}

struct PlanDragBridge: UIViewRepresentable {
    let drag: PlanDrag
    var mark: PlanDragMark?
    var navigate: ((PlanDragNavigation) -> Void)?
    var drop: ((Set<UUID>, PlanTaskPlacement) -> Bool)?

    func makeUIView(context: Context) -> PlanDragMarker {
        let marker = PlanDragMarker()
        marker.isUserInteractionEnabled = false
        marker.owner = drag
        marker.isSurface = mark == nil
        if mark != nil { drag.add(marker) }
        return marker
    }

    func updateUIView(_ marker: PlanDragMarker, context: Context) {
        marker.mark = mark
        if marker.isSurface {
            drag.navigate = navigate
            drag.drop = drop
        }
    }

    static func dismantleUIView(_ marker: PlanDragMarker, coordinator: ()) {
        if marker.isSurface {
            marker.owner?.attach(to: nil)
            marker.owner?.navigate = nil
            marker.owner?.drop = nil
        } else {
            marker.owner?.remove(marker)
        }
    }
}

extension View {
    @MainActor @ViewBuilder func planDragMark(_ drag: PlanDrag?, _ mark: PlanDragMark) -> some View {
        if let drag { background(PlanDragBridge(drag: drag, mark: mark)) } else { self }
    }
}

struct PlanDragPreview: View {
    @ObservedObject var position: PlanDragPosition
    let title: String
    let count: Int

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            let width = max(0, min(220, geometry.size.width - 32))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .frame(maxWidth: width)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .background {
                    if count > 1 {
                        RoundedRectangle(cornerRadius: 12).fill(Color.plannerAccent.opacity(0.28)).offset(x: 3, y: 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if count > 1 {
                        Text("\(count)").font(.caption2.bold()).foregroundStyle(.white)
                            .padding(5).background(Color.plannerAccent, in: Capsule()).offset(x: 7, y: -7)
                    }
                }
                .shadow(color: .black.opacity(0.17), radius: 8, y: 4)
                .position(
                    x: min(max(width / 2 + 8, position.point.x - origin.x), geometry.size.width - width / 2 - 8),
                    y: max(26, position.point.y - origin.y - 37)
                )
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
