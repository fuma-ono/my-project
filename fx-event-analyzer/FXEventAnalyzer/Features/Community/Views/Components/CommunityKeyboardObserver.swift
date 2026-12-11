import SwiftUI
import UIKit

/// キーボードの高さを追う(コメント入力欄を持ち上げるため)。
/// `V5Viewport` は画面全体(キーボード領域を含む)を使うため、標準のキーボード回避が効かない。
/// 高さは実寸 pt。固定キャンバスの単位への換算は `liftInCanvasUnits`(V5Viewport の拡大率 = 画面幅 / 234 と同じ式)。
@MainActor
final class CommunityKeyboardObserver: ObservableObject {
    @Published private(set) var height: CGFloat = 0

    private var token: NSObjectProtocol?

    init() {
        token = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
                return
            }
            let overlap = max(0, UIScreen.main.bounds.height - frame.minY)
            Task { @MainActor in
                self?.height = overlap
            }
        }
    }

    deinit {
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }

    /// 固定キャンバス(234 幅)の単位で、入力欄を持ち上げる量。
    var liftInCanvasUnits: CGFloat {
        let bounds = UIScreen.main.bounds
        let scale = min(bounds.width / V5P.W, bounds.height / V5P.H)
        return scale > 0 ? height / scale : 0
    }
}
