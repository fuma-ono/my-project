import SwiftUI

/// 公式アンケートのカード(stages_v7 s1_09 の 6 状態)。
/// - 1 open(投票できる。結果は投票後)/ 2 voted(投票済み。あなたの回答と結果)/ 3 closed(終了。最終結果)は `CommunityPollCardView`。
/// - 4 loading / 5 empty(実施中なし。人数・割合は出さない)/ 6 error は `CommunityPollPlaceholderCard`。
/// 結果(割合・人数)は `CommunityPollCardDisplay` が出してよいときだけ値を持つ(クライアントで割合を推測しない)。
/// 「投票する」は通常のボタン(錠のアイコンなし)。投票の変更・取り消しは無い。

/// アンケートのカードの背景(左上に青い光の入ったカード)。
private struct CommunityPollBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CommunityMetrics.u(24), style: .continuous)
        shape
            .fill(CommunityPalette.pollCardGradient)
            .overlay(
                shape.fill(
                    RadialGradient(
                        colors: [Color(red: 0, green: 140 / 255, blue: 1).opacity(0.45), Color.clear],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: CommunityMetrics.u(380)
                    )
                )
            )
            .overlay(shape.stroke(CommunityPalette.pollBorder, lineWidth: CommunityMetrics.u(2)))
            .shadow(color: Color(red: 0, green: 150 / 255, blue: 220 / 255).opacity(0.3), radius: 1.5)
    }
}

/// 見出しの行(メガホン + 「公式アンケート」+ 右側の吹き出し)。
private struct CommunityPollHeaderRow: View {
    let callout: String
    let isClosed: Bool
    var showsClock = false

    var body: some View {
        HStack(spacing: CommunityMetrics.u(16) - 0.2) {
            CommunityMegaphoneIcon()
                .frame(width: CommunityMetrics.u(49), height: CommunityMetrics.u(40))
                .foregroundStyle(Color.white)
                .accessibilityHidden(true)
            CommunityFont.text(CommunityViewText.pollHeader.text, px: 28)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: CommunityMetrics.u(8))
            HStack(spacing: CommunityMetrics.u(8)) {
                if showsClock {
                    Image(systemName: "clock")
                        .font(.system(size: CommunityMetrics.u(22)))
                        .accessibilityHidden(true)
                }
                CommunityFont.text(callout, px: 22)
                    .lineLimit(1)
                    .fixedSize()
            }
                .foregroundStyle(isClosed ? CommunityPalette.textSecondary : Color(red: 140 / 255, green: 201 / 255, blue: 1))
                .padding(.horizontal, CommunityMetrics.u(22))
                .frame(height: CommunityMetrics.u(48))
                .background(
                    Capsule()
                        .fill(Color(red: 2 / 255, green: 60 / 255, blue: 130 / 255).opacity(0.45))
                        .overlay(Capsule().stroke(CommunityPalette.hex(0x0A63C0), lineWidth: CommunityMetrics.u(2)))
                )
        }
    }
}

/// 選択肢の結果をドーナツで示す(割合の順に色を分ける。中央に最多の割合)。
private struct CommunityPollDonut: View {
    let options: [CommunityPollOptionDisplay]
    let centerText: String?

    var body: some View {
        ZStack {
            Circle()
                .stroke(CommunityPalette.pollTrack, lineWidth: CommunityMetrics.u(26))
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                Circle()
                    .trim(from: segment.start, to: segment.end)
                    .stroke(segment.color, style: StrokeStyle(lineWidth: CommunityMetrics.u(26), lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            if let centerText {
                CommunityFont.text(centerText, px: 26)
                    .foregroundStyle(Color.white)
            }
        }
        .padding(CommunityMetrics.u(13))
        .frame(width: CommunityMetrics.u(172), height: CommunityMetrics.u(172))
        .accessibilityHidden(true)
    }

    private struct Segment {
        let start: CGFloat
        let end: CGFloat
        let color: Color
    }

    private var segments: [Segment] {
        var result: [Segment] = []
        var cursor: Double = 0
        for (index, option) in options.enumerated() {
            guard let fraction = option.fraction, fraction > 0 else { continue }
            let end = min(cursor + fraction, 1)
            result.append(Segment(
                start: CGFloat(cursor),
                end: CGFloat(end),
                color: CommunityPalette.pollBars[index % CommunityPalette.pollBars.count]
            ))
            cursor = end
        }
        return result
    }
}

struct CommunityPollCardView: View {
    let display: CommunityPollCardDisplay
    @Binding var selectedOptionId: String?
    let isVoting: Bool
    /// 投票の失敗の一文(重複・締切・通信など)。nil なら出さない。
    let failureText: String?
    let onVote: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CommunityMetrics.u(8)) {
            CommunityPollHeaderRow(
                callout: Self.headerCallout(display),
                isClosed: display.status == .closed,
                showsClock: Self.showsClockInHeader(display)
            )
            questionRow
            if display.showsResults || display.status == .open {
                // 見本 s1_01: 選択肢は左、右に「結果は投票後」の破線の円(投票後・終了後は結果の円)。
                // 見本の計測値: 選択肢の幅 131(478px)、右の円の中心はカード左端から 178。上は設問の下の余白を 2.1 詰める。
                HStack(alignment: .center, spacing: 0) {
                    optionsColumn
                        .frame(width: CommunityMetrics.u(478))
                    Spacer(minLength: 0)
                    // 「結果は投票後」の円の中心を、下の「投票する」ボタンの中心に揃える(2026-12-21 オーナー指示)。
                    trailingVisual
                        .frame(width: CommunityMetrics.u(233))
                        .padding(.trailing, -3.1)
                }
                // 設問と最初の選択肢の間に余白をあける(2026-12-21 オーナー指示)。
                .padding(.top, 3)
            } else {
                optionsColumn
            }
            if display.isSmallSample {
                CommunityFont.text(CommunityPollText.smallSample.text, px: 20)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let mine = display.myAnswerText, display.status != .open {
                CommunityFont.text(mine, px: 20)
                    .foregroundStyle(CommunityPalette.linkLight)
                    .accessibilityIdentifier("community.poll.myAnswer")
            }
            footerRow
                .padding(.top, CommunityMetrics.u(8) + 3.65)
                .padding(.trailing, -3.1)
            if let failureText {
                CommunityFont.text(failureText, px: 21)
                    .foregroundStyle(CommunityPalette.hex(0xF25577))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("community.poll.failure")
            }
        }
        .padding(.leading, CommunityMetrics.u(37))
        .padding(.trailing, CommunityMetrics.u(28))
        .padding(.top, CommunityMetrics.u(20))
        .padding(.bottom, CommunityMetrics.u(14.6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CommunityPollBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("community.poll.card.\(display.id)")
    }

    // MARK: 設問

    /// 設問(最大 2 行)と、その右の「残り N日」(時計つき。見本 s1_01)。長い設問でも残り時間は右に残し、はみ出させない。
    private var questionRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: CommunityMetrics.u(24) + 4.6) {
            CommunityFont.text(display.question, px: 34)
                .foregroundStyle(Color.white)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if display.status == .closed {
                CommunityFont.text(CommunityViewText.pollFinalResults.text, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            } else if let remaining = Self.remainingChipText(display) {
                HStack(spacing: CommunityMetrics.u(8)) {
                    Image(systemName: "clock")
                        .font(.system(size: CommunityMetrics.u(24.5)))
                        .accessibilityHidden(true)
                    CommunityFont.text(remaining, px: 22)
                        .lineLimit(1)
                }
                .offset(y: -1)
                .foregroundStyle(CommunityPalette.textSecondary)
                .fixedSize()
                .layoutPriority(1)
                .accessibilityIdentifier("community.poll.remaining")
            }
            Spacer(minLength: 0)
        }
    }

    /// 見出しの右側の吹き出し。受付中・投票済みは「みんなで投票しよう!」、終了は終了の文言(見本 s1_01・s1_09)。
    static func headerCallout(_ display: CommunityPollCardDisplay) -> String {
        switch display.status {
        case .closed: return CommunityViewText.pollClosedCallout.text
        case .open, .voted: return CommunityViewText.pollCallout.text
        }
    }

    /// 見出しの吹き出しに時計を付けるか(残り時間は設問の右へ移したため、常に付けない)。
    static func showsClockInHeader(_ display: CommunityPollCardDisplay) -> Bool { false }

    /// 設問の右に出す残り時間(受付中で残り時間があるときだけ)。
    static func remainingChipText(_ display: CommunityPollCardDisplay) -> String? {
        display.status == .open ? display.remainingText : nil
    }

    // MARK: 選択肢

    @ViewBuilder private var optionsColumn: some View {
        if display.showsResults {
            VStack(spacing: CommunityMetrics.u(12)) {
                ForEach(Array(display.options.enumerated()), id: \.element.id) { index, option in
                    resultRow(option, index: index)
                }
            }
        } else {
            VStack(spacing: CommunityMetrics.u(11.5)) {
                ForEach(display.options) { option in
                    radioRow(option)
                }
            }
        }
    }

    private func radioRow(_ option: CommunityPollOptionDisplay) -> some View {
        let isSelected = selectedOptionId == option.id
        return Button {
            guard display.canVote, !isVoting else { return }
            selectedOptionId = option.id
        } label: {
            HStack(spacing: CommunityMetrics.u(16)) {
                ZStack {
                    Circle()
                        .stroke(isSelected ? CommunityPalette.accent : CommunityPalette.textSecondary, lineWidth: CommunityMetrics.u(2))
                        .frame(width: CommunityMetrics.u(28), height: CommunityMetrics.u(28))
                    if isSelected {
                        Circle()
                            .fill(CommunityPalette.accent)
                            .frame(width: CommunityMetrics.u(16), height: CommunityMetrics.u(16))
                    }
                }
                CommunityFont.text(option.label, px: 25)
                    .foregroundStyle(CommunityPalette.textBody)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, CommunityMetrics.u(18))
            .frame(maxWidth: .infinity, minHeight: CommunityMetrics.u(45))
            .background(
                Capsule()
                    .fill(CommunityPalette.optionFill)
                    .overlay(
                        Capsule().stroke(
                            isSelected ? CommunityPalette.accent : CommunityPalette.optionBorder,
                            lineWidth: CommunityMetrics.u(2)
                        )
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!display.canVote || isVoting)
        .accessibilityLabel(option.label)
        .accessibilityHint(CommunityViewText.a11yPollOptionHint.text)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("community.poll.option.\(option.id)")
    }

    private func resultRow(_ option: CommunityPollOptionDisplay, index: Int) -> some View {
        HStack(spacing: CommunityMetrics.u(14)) {
            CommunityFont.text(option.label, px: 22)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .frame(width: CommunityMetrics.u(96), alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(CommunityPalette.pollTrack)
                    .frame(height: CommunityMetrics.u(21))
                if let fraction = option.fraction {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(CommunityPalette.pollBars[index % CommunityPalette.pollBars.count])
                            .frame(width: max(CommunityMetrics.u(21), proxy.size.width * CGFloat(fraction)))
                    }
                    .frame(height: CommunityMetrics.u(21))
                }
            }
            CommunityFont.text(option.percentText ?? option.votesText ?? "", px: 22)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .frame(width: CommunityMetrics.u(70), alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.label)
        .accessibilityValue(option.percentText ?? option.votesText ?? "")
        .accessibilityAddTraits(option.isMine ? .isSelected : [])
    }

    // MARK: 右側(結果の円・「結果は投票後」)

    @ViewBuilder private var trailingVisual: some View {
        if display.showsResults {
            if display.options.contains(where: { $0.fraction != nil }) {
                CommunityPollDonut(options: display.options, centerText: display.centerPercentText)
            }
        } else {
            ZStack {
                Circle()
                    .stroke(
                        CommunityPalette.textDisabled,
                        style: StrokeStyle(lineWidth: CommunityMetrics.u(2), dash: [CommunityMetrics.u(6), CommunityMetrics.u(6)])
                    )
                    .frame(width: CommunityMetrics.u(75), height: CommunityMetrics.u(75))
                CommunityFont.text(CommunityViewText.pollResultsAfterVote.text, px: 20)
                    .foregroundStyle(CommunityPalette.textDisabled)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityHidden(true)
        }
    }

    // MARK: 下段

    private var footerRow: some View {
        HStack(spacing: CommunityMetrics.u(16)) {
            if let voters = display.voterCountText {
                Image(systemName: "person.2.fill")
                    .font(.system(size: CommunityMetrics.u(24)))
                    .foregroundStyle(CommunityPalette.linkLight)
                    .accessibilityHidden(true)
                CommunityFont.text(voters, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .lineLimit(1)
            } else if display.status == .open {
                CommunityFont.text(CommunityPollText.resultsAfterVote.text, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: CommunityMetrics.u(8))
            voteButton
        }
    }

    @ViewBuilder private var voteButton: some View {
        switch display.status {
        case .open:
            let canSubmit = selectedOptionId != nil && !isVoting
            Button {
                if let selectedOptionId { onVote(selectedOptionId) }
            } label: {
                ZStack {
                    if isVoting {
                        ProgressView().tint(.white).scaleEffect(0.5)
                    } else {
                        CommunityFont.text(CommunityPollText.vote.text, px: 24)
                            .foregroundStyle(canSubmit ? Color.white : CommunityPalette.textDisabled)
                            .lineLimit(1)
                    }
                }
                .frame(width: CommunityMetrics.u(233), height: CommunityMetrics.u(62))
                .background(
                    Capsule()
                        .fill(canSubmit ? AnyShapeStyle(CommunityPalette.primaryGradient) : AnyShapeStyle(CommunityPalette.disabledButtonFill))
                        .overlay(
                            Capsule().stroke(
                                canSubmit ? CommunityPalette.primaryBorder : CommunityPalette.disabledButtonBorder,
                                lineWidth: CommunityMetrics.u(2)
                            )
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
            .accessibilityLabel(CommunityPollText.vote.text)
            .accessibilityIdentifier("community.poll.vote")
        case .voted:
            statusPill(text: CommunityPollText.voted.text, showsCheck: true)
        case .closed:
            statusPill(text: CommunityViewText.pollVoteClosedButton.text, showsCheck: false)
        }
    }

    private func statusPill(text: String, showsCheck: Bool) -> some View {
        HStack(spacing: CommunityMetrics.u(10)) {
            if showsCheck {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: CommunityMetrics.u(26)))
                    .foregroundStyle(CommunityPalette.accent)
            }
            CommunityFont.text(text, px: 24)
                .foregroundStyle(CommunityPalette.textDisabled)
                .lineLimit(1)
        }
        .frame(width: CommunityMetrics.u(233), height: CommunityMetrics.u(62))
        .background(
            Capsule()
                .fill(CommunityPalette.disabledButtonFill)
                .overlay(Capsule().stroke(CommunityPalette.disabledButtonBorder, lineWidth: CommunityMetrics.u(2)))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

// MARK: - 4 loading / 5 empty / 6 error

/// アンケート欄の読み込み中・実施中なし・エラー(s1_09 の 4〜6)。カードと同じ背景に入れる。
struct CommunityPollPlaceholderCard: View {
    enum Kind: Equatable {
        case loading
        case empty
        case error(message: String)
    }

    let kind: Kind
    var onRetry: (() -> Void)?

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.horizontal, CommunityMetrics.u(37))
            .padding(.vertical, CommunityMetrics.u(36))
            .background(CommunityPollBackground())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }

    private var identifier: String {
        switch kind {
        case .loading: return "community.poll.loading"
        case .empty: return "community.poll.empty"
        case .error: return "community.poll.error"
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .loading:
            VStack(alignment: .leading, spacing: CommunityMetrics.u(16)) {
                bar(width: 270, height: 30)
                bar(width: 340, height: 34)
                ForEach(0..<3, id: \.self) { _ in
                    bar(width: 480, height: 46)
                }
                CommunityFont.text(CommunityViewText.pollLoading.text, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CommunityViewText.a11yLoading.text)
        case .empty:
            VStack(spacing: CommunityMetrics.u(14)) {
                Image(systemName: "megaphone.fill")
                    .font(.system(size: CommunityMetrics.u(40)))
                    .foregroundStyle(CommunityPalette.textDisabled)
                    .accessibilityHidden(true)
                CommunityFont.text(CommunityViewText.pollEmptyTitle.text, px: 28)
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                CommunityFont.text(CommunityViewText.pollEmptyMessage.text, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .error(let message):
            VStack(spacing: CommunityMetrics.u(14)) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: CommunityMetrics.u(40)))
                    .foregroundStyle(CommunityPalette.eventText)
                    .accessibilityHidden(true)
                CommunityFont.text(CommunityViewText.pollErrorTitle.text, px: 28)
                    .foregroundStyle(Color.white)
                    .accessibilityAddTraits(.isHeader)
                CommunityFont.text(message, px: 21)
                    .foregroundStyle(CommunityPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let onRetry {
                    CommunityOutlineButton(
                        title: CommunityPollText.retry.text,
                        px: 24,
                        textColor: Color.white,
                        minWidth: 200,
                        height: 58,
                        action: onRetry
                    )
                }
            }
        }
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: CommunityMetrics.u(height / 2), style: .continuous)
            .fill(Color(red: 80 / 255, green: 130 / 255, blue: 200 / 255).opacity(0.22))
            .frame(width: CommunityMetrics.u(width), height: CommunityMetrics.u(height))
    }
}

// MARK: - フィード先頭のアンケート欄

/// `CommunityPollViewModel` を観測して、一覧の状態に応じたカードを縦に並べる(複数あれば受付中の並びのまま)。
/// 選択中の選択肢は、投票を押すまでこの View の `@State`(アンケート ID ごと)。
struct CommunityPollSectionView: View {
    @ObservedObject var viewModel: CommunityPollViewModel
    @State private var selections: [String: String] = [:]

    var body: some View {
        switch viewModel.state {
        case .loading:
            CommunityPollPlaceholderCard(kind: .loading)
        case .empty:
            CommunityPollPlaceholderCard(kind: .empty)
        case .error(let failure):
            CommunityPollPlaceholderCard(
                kind: .error(message: CommunityModerationText.message(for: failure).text),
                onRetry: { Task { await viewModel.load() } }
            )
        case .loaded(let polls):
            VStack(spacing: CommunityMetrics.u(24)) {
                ForEach(polls) { poll in
                    CommunityPollCardView(
                        display: CommunityPollCardDisplay(poll: poll, now: Date()),
                        selectedOptionId: Binding(
                            get: { selections[poll.id] },
                            set: { selections[poll.id] = $0 }
                        ),
                        isVoting: viewModel.votingPollIds.contains(poll.id),
                        failureText: viewModel.voteFailures[poll.id].map { CommunityPollText.message(for: $0).text },
                        onVote: { optionId in
                            Task { await viewModel.vote(pollId: poll.id, optionId: optionId) }
                        }
                    )
                }
            }
        }
    }
}

/// 見本のメガホン(持ち手・ラッパ・音の波)。49×40 の見本の px 座標で描く。
struct CommunityMegaphoneIcon: View {
    var body: some View {
        GeometryReader { proxy in
            let k = proxy.size.width / 49
            ZStack {
                MegaphoneBody().fill(style: FillStyle(eoFill: true))
                MegaphoneWave().stroke(style: StrokeStyle(lineWidth: 3 * k, lineCap: .round))
            }
        }
    }

    private struct MegaphoneBody: Shape {
        func path(in rect: CGRect) -> Path {
            let k = rect.width / 49
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: rect.minX + x * k, y: rect.minY + y * k, width: w * k, height: h * k)
            }
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.minX + x * k, y: rect.minY + y * k)
            }
            var path = Path()
            path.addRoundedRect(in: r(1, 10, 14, 14), cornerSize: CGSize(width: 4 * k, height: 4 * k))
            path.move(to: pt(17, 10))
            path.addLine(to: pt(38, 0))
            path.addLine(to: pt(39, 1))
            path.addLine(to: pt(39, 36))
            path.addLine(to: pt(38, 37))
            path.addLine(to: pt(17, 27))
            path.closeSubpath()
            path.addRoundedRect(in: r(33, 5, 3, 20), cornerSize: CGSize(width: 1.5 * k, height: 1.5 * k))
            path.move(to: pt(7, 28))
            path.addLine(to: pt(14, 28))
            path.addLine(to: pt(18, 38))
            path.addLine(to: pt(11, 38))
            path.closeSubpath()
            return path
        }
    }

    private struct MegaphoneWave: Shape {
        func path(in rect: CGRect) -> Path {
            let k = rect.width / 49
            var path = Path()
            path.addArc(
                center: CGPoint(x: rect.minX + 40 * k, y: rect.minY + 19 * k),
                radius: 7 * k,
                startAngle: .degrees(-50),
                endAngle: .degrees(50),
                clockwise: false
            )
            return path
        }
    }
}
