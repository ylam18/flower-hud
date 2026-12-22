import Foundation

/// One sample, used for both tracking and the independent release hit test.
struct GestureSelection {
    let distance: CGFloat
    private let angle: Double

    init(_ point: CGPoint, from center: CGPoint) {
        let dx = point.x - center.x, dy = point.y - center.y
        distance = hypot(dx, dy)
        angle = atan2(dy, dx)
    }

    func primary(count: Int) -> Int? {
        guard distance >= FlowerLayout.deadzone else { return nil }
        return nearest(count) { FlowerLayout.angle(for: $0, count: count) }
    }

    func window(anchor: Int, apps: Int, windows: Int) -> Int? {
        guard distance >= FlowerLayout.collapseThreshold else { return nil }
        let base = FlowerLayout.angle(for: anchor, count: apps)
        return nearest(windows) { FlowerLayout.subAngle(for: $0, count: windows, base: base) }
    }

    private func nearest(_ count: Int, direction: (Int) -> Double) -> Int? {
        var best: Int?
        var smallest = Double.infinity
        for i in 0..<count {
            let delta = abs(angle - direction(i)).truncatingRemainder(dividingBy: 2 * .pi)
            let gap = min(delta, 2 * .pi - delta)
            if gap < smallest {
                best = i
                smallest = gap
            }
        }
        return best
    }
}

/// Main-loop scheduler for replaceable requests. Cancelled calls keep their
/// slot until they return. Only the newest waiting request survives.
final class LatestWork<Value> {
    typealias Job = () async -> Value
    private let maxActive: Int
    private var active: [Int: (target: String?, task: Task<Void, Never>)] = [:]
    private var waiting: (target: String?, start: () -> Void)?
    private var generation = 0

    init(maxActive: Int = 2) {
        self.maxActive = maxActive
    }

    func cancel() {
        generation += 1
        waiting = nil
        for request in active.values { request.task.cancel() }
    }

    func submit(target: String? = nil, _ job: @escaping Job, publish: @escaping (Value) -> Void) {
        cancel()
        let id = generation
        let start = { [weak self] in
            guard let self else { return }
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                let value = await job()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.active[id] = nil
                    if id == self.generation { publish(value) }
                    self.runNext()
                }
            }
            self.active[id] = (target, task)
        }
        waiting = (target, start)
        runNext()
    }

    private func runNext() {
        guard let next = waiting, active.count < maxActive else { return }
        // A repeat visit to the same stalled app must not take the second slot.
        if let target = next.target, active.values.contains(where: { $0.target == target }) { return }
        waiting = nil
        next.start()
    }
}
