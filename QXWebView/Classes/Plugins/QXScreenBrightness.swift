import UIKit

/// 系统亮度是整机的。多个页面后设置的优先，全部释放后恢复原值。仅在主线程使用。
enum QXScreenBrightness {
    private static var original: CGFloat = 0
    private static var holders: [(owner: UUID, value: CGFloat)] = []

    static var current: Double { (Double(UIScreen.main.brightness) * 100).rounded() / 100 }

    static func hold(_ owner: UUID, value: CGFloat) {
        if holders.isEmpty { original = UIScreen.main.brightness }
        holders.removeAll { $0.owner == owner }
        holders.append((owner, value))
        UIScreen.main.brightness = value
    }

    static func release(_ owner: UUID) {
        guard let index = holders.firstIndex(where: { $0.owner == owner }) else { return }
        holders.remove(at: index)
        UIScreen.main.brightness = holders.last?.value ?? original
    }
}
