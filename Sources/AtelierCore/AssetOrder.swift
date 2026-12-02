import Foundation

public enum AssetOrder {
    public static func normalized(_ saved: [UUID], available: [UUID]) -> [UUID] {
        let allowed = Set(available)
        var seen = Set<UUID>()
        return (saved + available).filter { allowed.contains($0) && seen.insert($0).inserted }
    }
    public static func moving(_ ids: Set<UUID>, before target: UUID, in order: [UUID]) -> [UUID] {
        guard !ids.contains(target), order.contains(target) else { return order }
        let moved = order.filter { ids.contains($0) }
        var remaining = order.filter { !ids.contains($0) }
        guard let index = remaining.firstIndex(of: target) else { return order }
        remaining.insert(contentsOf: moved, at: index)
        return remaining
    }
}
