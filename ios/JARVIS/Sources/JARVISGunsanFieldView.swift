import SwiftUI

/// 방 탁자 위 찻잔을 누르면 여는 화면 (2026-12-10 DECHIVE).
/// 군산닷컴 답사 수첩: 군산닷컴이 뭔지, 현장에서 무엇을 찍고 재 와야 하는지.
/// 장소마다 꼭 챙길 5가지는 눌러서 체크하고, "다음 장소"를 누르면 비운다 (이 아이폰에만 저장).
struct JARVISGunsanFieldView: View {
    static let preview = URL(string: "https://gunsan-com.vercel.app")!
    static let tripDraft = URL(string: "https://claude.ai/artifact/RW67e3ybCPEpBhafVzRqCf")!
    private static let checksKey = "gunsan.field.checks.v1"
    private static let placeKey = "gunsan.field.place.v1"

    @Environment(\.openURL) private var openURL
    @State private var checked: Set<String> = Set(UserDefaults.standard.stringArray(forKey: checksKey) ?? [])
    @State private var place: String = UserDefaults.standard.string(forKey: placeKey) ?? ""

    private let accent = Color(red: 1, green: 0.78, blue: 0.5)

    /// 장소마다 꼭 챙길 것 (일정표 계산이 바로 쓰는 값)
    private let musts: [(id: String, title: String, how: String)] = [
        ("entrance", "입구 위치", "입구 앞에서 위치 켜고 사진, 또는 네이버 지도 공유 링크"),
        ("stay", "머무는 시간", "들어갈 때·나올 때 시각. 빠르게 / 보통 / 여유"),
        ("hours", "운영시간 안내판 사진", "운영시간·휴무·마지막 입장·브레이크타임"),
        ("price", "요금표·메뉴판 사진", "어른·어린이·단체, 대표 메뉴 가격"),
        ("walk", "다음 장소까지 걸은 시간", "스톱워치로 출발 → 도착 (계단·오르막·신호 포함)")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                Button { openURL(Self.preview) } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(JARVISPalette.white)
                        .frame(width: 43, height: 43)
                        .roomGlass(Circle())
                }
                .accessibilityLabel("군산닷컴 미리보기 열기")
            }
            .padding(.top, 22)

            about
            checklist
            section("오늘 답사 코스 · 근대 시내 한 바퀴", icon: "figure.walk", lines: [
                "초원사진관 → 동국사 → 신흥동 일본식 가옥",
                "→ 근대역사박물관 일대 (근대미술관 · 진포해양테마공원)",
                "→ 이성당 → 월명공원",
                "구간마다 걸은 시간을 재요. 식당·카페는 이 길 위에서 들른 곳만."
            ])
            section("있으면 일정표가 똑똑해지는 것", icon: "plus.circle", lines: [
                "공통 · 주차(무료/유료, 입구까지 걷는 시간) · 실내/실외 · 화장실 · 유모차·휠체어 · 반려동물 · 붐비는 시간 · 사진 잘 나오는 자리",
                "식당 · 브레이크타임 · 라스트오더 · 주말 대기 시간 · 좌석·단체 · 혼밥 · 예약 · 1인당 얼마",
                "카페 · 좌석 · 뷰(창가·바다·호수) · 오래 앉기 괜찮은지 · 유명 빵",
                "숙소 · 체크인/아웃 · 최대 인원 · 주차 · 조식 · 걸어서 갈 명소",
                "섬 · 버스 시간표 사진 · 물때 따라 못 가는 곳 · 일몰 자리 · 걷기/자전거/차"
            ])
            section("채널용으로 같이 찍기", icon: "camera", lines: [
                "입구 사진 1장 (처음 온 사람이 알아보게)",
                "가로 사진 3~5장 (사이트 본문)",
                "세로 영상 15~30초 (쇼츠·릴스, 걸어 들어가는 장면)",
                "현장 한 줄 메모 · \"생각보다 작음, 20분이면 됨\"",
                "다른 사람 얼굴은 크게 안 나오게 · 가게 안은 여쭙고 찍기"
            ])
            links
        }
        .onChange(of: checked) { _, value in UserDefaults.standard.set(Array(value), forKey: Self.checksKey) }
        .onChange(of: place) { _, value in UserDefaults.standard.set(value, forKey: Self.placeKey) }
    }

    /// 군산닷컴이 뭔지 한 장에
    private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "map")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                Text("군산닷컴 · 군산.com")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white.opacity(0.9))
            }
            Text("직접 걸어 확인한 군산 여행 정보")
                .font(JARVISRoom.hand(26))
                .padding(.top, 4)
            line("핵심 기능", "내 여행 만들기 · 담은 곳으로 동선·소요 시간·카페 추천 일정표 → PDF")
            line("차별점", "직접 재 온 숫자(걸은 시간·머무는 시간·대기) · 내가 고른 곳으로 짜기 · 직접 찍은 사진·영상")
            line("비교", "군산각(대구 AI 회사)은 공공데이터뿐, 이동 시간·식비가 비어 있음")
            line("지금", "미리보기 gunsan-com.vercel.app · 도메인은 나중에 · 문의 gunsan-com@naver.com")
            line("채널", "유튜브 · 인스타 · 스레드 · 네이버 블로그 · 네이버 카페 하루 1개")
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func line(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent.opacity(0.9))
                .frame(width: 56, alignment: .leading)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(JARVISPalette.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 장소마다 꼭 챙길 5가지 (눌러서 체크)
    private var checklist: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("장소마다 꼭 5가지")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(checked.count)/\(musts.count)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(checked.count == musts.count ? Color(red: 0.62, green: 0.93, blue: 0.7) : JARVISPalette.white.opacity(0.6))
            }
            TextField("지금 장소 이름", text: $place)
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                .padding(.top, 12)
                .padding(.bottom, 6)

            ForEach(musts, id: \.id) { item in
                let on = checked.contains(item.id)
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if on { checked.remove(item.id) } else { checked.insert(item.id) }
                    }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundStyle(on ? Color(red: 0.62, green: 0.93, blue: 0.7) : JARVISPalette.white.opacity(0.45))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title)
                                .font(.system(size: 15, weight: .semibold))
                                .strikethrough(on, color: JARVISPalette.white.opacity(0.4))
                            Text(item.how)
                                .font(.system(size: 12))
                                .foregroundStyle(JARVISPalette.white.opacity(0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Button {
                withAnimation(.easeOut(duration: 0.2)) { checked = []; place = "" }
            } label: {
                Text("다음 장소로 (체크 비우기)")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)

            Text("걸은 시간 · 머무는 시간은 1순위예요. 공공데이터로는 못 채우는 군산닷컴만의 숫자.")
                .font(.system(size: 11))
                .foregroundStyle(JARVISPalette.white.opacity(0.5))
                .padding(.top, 10)
        }
        .foregroundStyle(JARVISPalette.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func section(_ title: String, icon: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
            }
            .padding(.bottom, 3)
            ForEach(lines, id: \.self) { text in
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(JARVISPalette.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(JARVISPalette.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .roomGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var links: some View {
        VStack(spacing: 10) {
            linkButton("사이트 미리보기", "gunsan-com.vercel.app", Self.preview)
            linkButton("내 여행 만들기 시안", "예시 데이터로 눌러 보기", Self.tripDraft)
        }
    }

    private func linkButton(_ title: String, _ sub: String, _ url: URL) -> some View {
        Button { openURL(url) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(sub).font(.system(size: 12)).foregroundStyle(JARVISPalette.white.opacity(0.6))
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(JARVISPalette.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: accent)
        }
        .buttonStyle(.plain)
    }
}
