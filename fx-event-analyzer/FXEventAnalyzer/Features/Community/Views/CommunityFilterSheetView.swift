import SwiftUI

/// 通貨ペア・イベントの絞り込みシート(stages_v7 s1_02・s1_04)。下から出るボトムシート。
/// 題名 → 選択肢(丸のラジオ。先頭は「すべて」)→「この条件で表示する」。選んだだけでは絞り込まず、ボタンで確定する。
/// ViewModel(`CommunityFilterSheetViewModel`)は選択を「下書き」として持ち、確定は `onApply` に下書きの絞り込みを渡す。
/// 読み込み中・空・失敗の絵は見本に無い(gap 文書 B6)ため、シート内の文字と再試行ボタンにした(HQ 既定)。
/// 標準のシートと同じく通常サイズ(固定キャンバスの拡大表示に入れない)。文字は NotoText(アプリ内の文字サイズが効く)。
struct CommunityFilterSheetView: View {
    enum Kind {
        case pair
        case event
    }

    let kind: Kind
    @ObservedObject var viewModel: CommunityFilterSheetViewModel
    var dateFormat: String = "YYYY/MM/DD"
    /// 確定した絞り込みと、チップに出す名前(通貨ペアの記号・イベント名)。
    let onApply: (CommunityFeedFilter, String?, String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            NotoText.text(title, size: 17)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.top, 22)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 0) {
                    content
                }
                .padding(.horizontal, 20)
            }
            applyButton
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(
            LinearGradient(
                colors: [CommunityPalette.sheetTop, CommunityPalette.sheetBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .task {
            switch kind {
            case .pair:
                if case .idle = viewModel.pairsState { await viewModel.loadPairs() }
            case .event:
                if case .idle = viewModel.eventsState { await viewModel.loadEvents() }
            }
        }
        .accessibilityIdentifier(kind == .pair ? "community.filter.pairSheet" : "community.filter.eventSheet")
    }

    private var title: String {
        kind == .pair ? CommunityViewText.pairSheetTitle.text : CommunityViewText.eventSheetTitle.text
    }

    // MARK: 選択肢

    @ViewBuilder private var content: some View {
        switch kind {
        case .pair:
            switch viewModel.pairsState {
            case .idle, .loading:
                loadingRow
            case .error(let failure):
                errorRow(failure) { Task { await viewModel.loadPairs() } }
            case .empty:
                emptyRow
            case .loaded(let items):
                optionRow(
                    id: "all",
                    title: CommunityViewText.allPairs.text,
                    subtitle: nil,
                    isSelected: viewModel.selectedPairId == nil
                ) { viewModel.clearPair() }
                ForEach(items) { item in
                    optionRow(
                        id: item.fxPairId,
                        title: item.symbol,
                        subtitle: nil,
                        isSelected: viewModel.selectedPairId == item.fxPairId
                    ) { viewModel.selectedPairId = item.fxPairId }
                }
            }
        case .event:
            switch viewModel.eventsState {
            case .idle, .loading:
                loadingRow
            case .error(let failure):
                errorRow(failure) { Task { await viewModel.loadEvents() } }
            case .empty:
                emptyRow
            case .loaded(let items):
                optionRow(
                    id: "all",
                    title: CommunityViewText.allEvents.text,
                    subtitle: nil,
                    isSelected: viewModel.selectedEventId == nil
                ) { viewModel.clearEvent() }
                ForEach(items) { item in
                    optionRow(
                        id: item.eventId,
                        title: item.name,
                        subtitle: CommunityEventFilterDisplay.dateText(item.date, dateFormat: dateFormat),
                        isSelected: viewModel.selectedEventId == item.eventId
                    ) { viewModel.selectedEventId = item.eventId }
                }
            }
        }
    }

    private func optionRow(
        id: String,
        title: String,
        subtitle: String?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        NotoText.text(title, size: 15)
                            .foregroundStyle(isSelected ? Color.white : CommunityPalette.textBody)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let subtitle {
                            NotoText.text(subtitle, size: 11.5)
                                .foregroundStyle(CommunityPalette.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    radio(isSelected: isSelected)
                }
                .padding(.vertical, 14)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(subtitle.map { "\(title)、\($0)" } ?? title)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("community.filter.option.\(id)")
            Rectangle()
                .fill(Color(red: 40 / 255, green: 120 / 255, blue: 200 / 255).opacity(0.25))
                .frame(height: 1)
        }
    }

    private func radio(isSelected: Bool) -> some View {
        ZStack {
            Circle()
                .stroke(isSelected ? CommunityPalette.accent : CommunityPalette.textSecondary, lineWidth: 1.5)
                .frame(width: 22, height: 22)
            if isSelected {
                Circle()
                    .fill(CommunityPalette.accent)
                    .frame(width: 12, height: 12)
            }
        }
        .accessibilityHidden(true)
    }

    private var loadingRow: some View {
        ProgressView()
            .tint(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .accessibilityLabel(CommunityViewText.a11yLoading.text)
    }

    private var emptyRow: some View {
        NotoText.text(CommunityViewText.filterOptionsEmpty.text, size: 14)
            .foregroundStyle(CommunityPalette.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }

    private func errorRow(_ failure: CommunityPostsFailure, retry: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            NotoText.text(CommunityFeedText.message(for: failure).text, size: 13)
                .foregroundStyle(CommunityPalette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) {
                NotoText.text(CommunityFeedText.retry.text, size: 14)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 24)
                    .frame(height: 38)
                    .background(
                        Capsule()
                            .fill(CommunityPalette.outlineFill)
                            .overlay(Capsule().stroke(CommunityPalette.outlineBorder, lineWidth: 1))
                    )
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .accessibilityIdentifier("community.filter.error")
    }

    // MARK: 確定

    private var applyButton: some View {
        Button {
            let pairLabel = selectedPairLabel
            let eventLabel = selectedEventLabel
            onApply(viewModel.draftFilter, pairLabel, eventLabel)
            dismiss()
        } label: {
            NotoText.text(CommunityViewText.applyFilter.text, size: 16)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    Capsule()
                        .fill(CommunityPalette.primaryGradient)
                        .overlay(Capsule().stroke(CommunityPalette.primaryBorder, lineWidth: 1))
                        .shadow(color: Color(red: 0, green: 120 / 255, blue: 1).opacity(0.5), radius: 4)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("community.filter.apply")
    }

    private var selectedPairLabel: String? {
        guard let id = viewModel.selectedPairId, case .loaded(let items) = viewModel.pairsState else { return nil }
        return items.first(where: { $0.fxPairId == id })?.symbol
    }

    private var selectedEventLabel: String? {
        guard let id = viewModel.selectedEventId, case .loaded(let items) = viewModel.eventsState else { return nil }
        return items.first(where: { $0.eventId == id })?.name
    }
}
