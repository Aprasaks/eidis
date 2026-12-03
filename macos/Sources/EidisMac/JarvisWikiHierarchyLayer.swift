import SwiftUI

/// 위키 보드에서 "상태 보여 줘" → 지식 계층 (2026-12-03 DECHIVE: "wiki는 세포 계층의 집합체").
/// 방 위에 기존 세포·신경 지식 지도(JarvisWikiGraphView)를 투명 유리로 띄운다.
/// "위키 열어 줘" → "상세정보 보여 줘"(흐름 대시보드) · "상세페이지 열어 줘"(사이트) · "상태 보여 줘"(지식 계층)는
/// 순서와 상관없이 서로 바뀐다. "원래대로"·"닫아" → 보드로.
enum JarvisWikiHierarchyIntent {
    static func wants(_ text: String) -> Bool {
        let t = text.lowercased().filter { !$0.isWhitespace }
        guard !["닫아", "꺼줘", "치워", "보여주지마", "열지마"].contains(where: t.contains) else { return false }
        let subject = ["상태", "지식계층", "계층", "지식지도", "지도", "세포", "그래프"].contains(where: t.contains)
        let ask = ["보여", "열어", "띄워", "알려", "봐줘", "어때"].contains(where: t.contains)
        return subject && ask && !t.contains("상세")
    }
}

struct JarvisWikiHierarchyLayer: View {
    @ObservedObject var store = JarvisWikiStore.shared
    let close: () -> Void
    @State private var selected: String?
    private let gold = JarvisWikiPalette.gold

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            JarvisWikiGraphView(store: store, selected: $selected)
                .overlay(alignment: .topLeading) { legend.padding(14) }
                .overlay(alignment: .bottomLeading) { selection.padding(14) }
        }
        .padding(20)
        .background(.ultraThinMaterial.opacity(0.55), in: RoundedRectangle(cornerRadius: 22))
        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.18)))
        .task {
            while !Task.isCancelled {
                await store.refresh()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .accessibilityIdentifier("jarvis-wiki-hierarchy")
    }

    private var header: some View {
        let domains = Set(store.articles.map(\.domain)).count
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("DECHIVE.WIKI · 지식 계층")
                .font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(gold)
            Text("글 \(store.articles.count)편 · 연결 \(store.links.count)개 · 분야 \(domains)/\(JarvisWikiPalette.domainNames.count) · 다음 주제 \(store.nextTopics.count)")
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(.white.opacity(0.82))
            Spacer()
            Text("상세정보 · 상세페이지 · 원래대로")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            .accessibilityLabel("지식 계층 닫고 보드로")
        }
    }

    private var legend: some View {
        let counts = Dictionary(grouping: store.articles, by: \.domain).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(counts.sorted { $0.value > $1.value }, id: \.key) { d, n in
                HStack(spacing: 7) {
                    Circle().fill(JarvisWikiPalette.color(d)).frame(width: 9, height: 9)
                    Text(JarvisWikiPalette.domainNames[d] ?? d)
                    Text("\(n)").monospacedDigit().foregroundStyle(.white.opacity(0.55))
                }
            }
            HStack(spacing: 7) {
                Circle().stroke(gold.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])).frame(width: 9, height: 9)
                Text("다음 주제")
            }
        }
        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.78))
        .allowsHitTesting(false)
    }

    @ViewBuilder private var selection: some View {
        if let id = selected, let a = store.articles.first(where: { $0.id == id }) {
            let linked = store.links.filter { $0.0 == id || $0.1 == id }.count
            VStack(alignment: .leading, spacing: 4) {
                Text(a.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text((JarvisWikiPalette.domainNames[a.domain] ?? a.domain) + " · 출처 확인 \(a.evidenceCount)건 · 연결 \(linked)개")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(12)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        } else {
            Text("세포를 누르면 연결된 글이 밝아져요 · 끌어서 옮기고, 두 손가락으로 확대")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
        }
    }
}
