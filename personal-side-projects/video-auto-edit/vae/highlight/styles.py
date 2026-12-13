"""目的別の編集スタイル(Phase 2-5、Owner の基本指示書「演出は目的別に AI が変える」)。

同じ素材から、目的に合わせて長さ・テンポ・つなぎ方・向き・重視する場面を変える。
「ペット・日常」は、動物の判定(CLIP の場面の種類)が当てにならないため未実装(評価素材で「動物」の確率が最も高かった
4 コマのうち 3 コマは、題字・猫のスタンプ付きの自撮り・庭のごみ袋だった。2026-12-12)。動物の検出を足してから作る。
数値は編集の一般的な目安からの初期値で、Owner の A/B で校正する(機械の物差しでは「目的に合うか」を測れない)。
"""

STYLES = {
    # 思い出の Vlog(これまでの既定。数値を変えない)
    "vlog": {"label": "Vlog(思い出)",
             "target": (10.0, 0.3, 15.0, 75.0),     # 完成の長さ = clip(a + b × 良い素材の秒数, 下限, 上限)
             "sec_per_cut": None,                   # 区間 1 つあたりの平均の長さの目安(切れ目の数の上限を決める)。None は planner の既定
             "max_cut": None,                       # 会話の無い区間の長さの上限(秒)。None は上限なし
             "cand_max": None,                      # 場面の候補の長さの上限(秒)。None は planner の既定(5 秒)
             "fill_min": None,                      # 長さを埋めるためだけに足す場面の評価の下限。None は planner の既定
             "weak_sec": None,                      # 見どころの少ない動画の代表の長さ。None は planner の既定
             "boost": {}, "face_boost": 0.0,        # 重視する場面の種類(見どころの加点)、人の顔の加点
             "mood": None,                          # BGM の雰囲気。None は素材から決める
             "dissolve": "chapter", "xfade": 0.5,   # つなぎ: chapter = 撮影時間が離れた境目だけディゾルブ、clip = 元の動画が変わる所すべて
             "orientation": "auto",                 # 書き出しの向き: auto = 採用した素材で多い向き、portrait = 縦(9:16)
             "fill": "blur"},                       # 向きの違う素材の埋め方: blur = 全体を見せて余白をぼかし、crop = 人の顔を中心に切り抜いて全面

    # SNS(リール・ショート): 短く、テンポよく、縦
    "sns": {"label": "SNS(短く・テンポよく)",
            "target": (8.0, 0.15, 15.0, 30.0), "sec_per_cut": 2.0, "max_cut": 3.0, "cand_max": None, "fill_min": 1.0, "weak_sec": 2.0,
            "boost": {}, "face_boost": 0.2, "mood": "bright", "dissolve": "none", "xfade": 0.0, "orientation": "portrait",
            "fill": "crop"},                        # Owner の A/B(2026-12-13)で、ぼかしより切り抜き(B)が選ばれた
    # シネマ: ゆったり長めの場面、ディゾルブ、情感のある BGM
    "cinema": {"label": "シネマ(ゆったり)",
               "target": (15.0, 0.4, 30.0, 90.0), "sec_per_cut": 4.5, "max_cut": None, "cand_max": 8.0, "weak_sec": 3.0,
               "boost": {"scenery": 0.5, "night": 0.5, "water": 0.4, "nature": 0.4}, "face_boost": 0.0,
               "mood": "emotional", "dissolve": "clip", "xfade": 0.8, "orientation": "auto",
               "fill": "blur"},
}
DEFAULT = "vlog"


def get(name):
    """スタイルの設定。知らない名前は既定(Vlog)にする"""
    return STYLES.get(name or DEFAULT, STYLES[DEFAULT])
