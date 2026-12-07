import Foundation

/// Mouse wheels and trackpads share bounded steps, so a large/coalesced delta
/// cannot suddenly resize the whole comparison grid.
enum WheelZoom {
    enum Target { case image, layout }

    static func magnificationFactor(_ magnification: CGFloat, target: Target) -> CGFloat {
        guard magnification.isFinite else { return 1 }
        let limit: CGFloat = target == .layout ? 0.01 : 0.04
        return exp(min(max(log(max(1 + magnification, 0.0001)), -limit), limit))
    }

    static func factor(deltaY: CGFloat, precise: Bool, target: Target) -> CGFloat {
        guard deltaY.isFinite, deltaY != 0 else { return 1 }
        let units = precise ? min(max(deltaY / 10, -1), 1) : (deltaY > 0 ? 1.0 : -1.0)
        let step: CGFloat = target == .layout ? 0.01 : 0.04
        return exp(units * step)
    }
}
