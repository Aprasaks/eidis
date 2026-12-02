import Foundation

/// 2026-12-02 문장 단위로 바로 말하기.
/// Qwen이 글자를 흘려 보내는 동안 끝난 문장만 잘라서 돌려준다. 같은 문장을 두 번 돌려주지 않는다.
struct JarvisSpeechChunker {
    /// 지금까지 잘라 간 글자 수 (앞 공백을 뺀 글 기준)
    private(set) var consumed = 0
    /// 이 길이보다 짧은 문장은 다음 문장과 합쳐서 말한다 ("네." 같은 한 단어가 따로 끊기지 않게)
    static let minimumLength = 4
    /// 끝맺음 부호 없이 길게 이어지면 쉼표·공백에서 끊는다
    static let longRun = 110
    private static let enders: Set<Character> = [".", "!", "?", "。", "…", "~", "！", "？"]

    mutating func take(_ raw: String, final: Bool) -> [String] {
        let text = Array(raw.drop(while: { $0.isWhitespace }))
        guard consumed < text.count else { return [] }
        var sentences: [String] = []
        var start = consumed
        var index = consumed
        while index < text.count {
            let ch = text[index]
            var cut: Int? = nil
            if ch == "\n" {
                cut = index + 1
            } else if Self.enders.contains(ch) {
                // 다음 글자가 와야 끝인지 안다 ("3.5", "..."). 다음이 공백이면 문장 끝.
                if index + 1 < text.count {
                    let next = text[index + 1]
                    if next.isWhitespace || next == "\"" || next == "”" || next == "'" || next == ")" { cut = index + 1 }
                } else if final {
                    cut = index + 1
                }
            } else if index - start >= Self.longRun, ch == "," || ch == "，" || ch == " " {
                cut = index + 1
            }
            if let cut {
                let piece = String(text[start..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
                if piece.isEmpty || piece.count >= Self.minimumLength {
                    if !piece.isEmpty { sentences.append(piece) }
                    start = cut
                    consumed = cut
                }
            }
            index += 1
        }
        if final, start < text.count {
            let rest = String(text[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { sentences.append(rest) }
            consumed = text.count
        }
        return sentences
    }
}

extension JarvisPhoneChat {
    /// 한 문장만 정리: 호칭의 '님'을 떼고, 하지 않을 일을 해 두겠다는 약속 문장이면 빈 글을 돌려준다.
    static func tidySentence(_ sentence: String) -> String {
        let promise = #"(메모|저장|기록|정리|적어)\S*\s*(둘게요|둘께요|드릴게요|드릴께요|드리겠습니다|두겠습니다|놓을게요|해둘게요)"#
        if sentence.range(of: promise, options: .regularExpression) != nil { return "" }
        return tidy(sentence).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 2026-12-02 말로 끊기: 이디스가 말하는 동안에도 마이크를 듣는다.
/// 스피커에서 나온 이디스 자기 목소리는 받아쓰기에 거의 같은 글로 찍히므로, 지금 말하는 답에 없는 말만 사람 말로 본다.
enum JarvisBargeIn {
    /// 이 말이 들리면 한 마디라도 바로 멈춘다
    static let stopWords = ["잠깐", "잠깐만", "그만", "멈춰", "스톱", "stop", "됐어", "아니야", "아니아니", "이디스", "자비스"]

    private static func compact(_ text: String) -> String {
        text.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
    private static func bigrams(_ s: String) -> Set<String> {
        let c = Array(s)
        guard c.count >= 2 else { return [] }
        return Set((0..<(c.count - 1)).map { String(c[$0...($0 + 1)]) })
    }

    /// 들린 글에서 이디스 답으로 설명되지 않는 부분 (사람이 한 말). 전부 메아리면 "".
    static func userWords(heard: String, speaking reply: String) -> String {
        let replyCompact = compact(reply)
        let replyPairs = bigrams(replyCompact)
        let tokens = heard.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var firstUser: Int? = nil
        for (i, token) in tokens.enumerated() {
            let t = compact(token)
            guard !t.isEmpty else { continue }
            let echo: Bool
            if replyCompact.contains(t) {
                echo = true
            } else if t.count >= 3 {
                // 조사·어미가 조금 다르게 찍혀도 이디스 말이면 글자쌍 대부분이 답에 있다
                let pairs = bigrams(t)
                let hit = pairs.filter { replyPairs.contains($0) }.count
                echo = Double(hit) / Double(max(1, pairs.count)) >= 0.6
            } else {
                echo = !stopWords.contains(t) && t.count < 2
            }
            if !echo { firstUser = i; break }
        }
        guard let firstUser else { return "" }
        return tokens[firstUser...].joined(separator: " ")
    }

    /// "잠깐", "그만"처럼 멈춤 말만 했는지 (그러면 질문으로 보내지 않고 계속 듣는다)
    static func isOnlyStop(_ text: String) -> Bool {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map { compact(String($0)) }.filter { !$0.isEmpty }
        return !tokens.isEmpty && tokens.allSatisfy { t in stopWords.contains(where: { t.hasPrefix($0) }) || t == "요" }
    }

    /// 사람이 끼어들었다고 볼지: 멈춤 말 하나, 또는 답에 없는 말이 두 낱말 이상 · 한글 네 글자 이상
    static func shouldInterrupt(userPart: String) -> Bool {
        let tokens = userPart.split(whereSeparator: { $0.isWhitespace }).map { compact(String($0)) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return false }
        if tokens.contains(where: { t in stopWords.contains(where: { t.hasPrefix($0) }) }) { return true }
        let letters = tokens.joined().count
        return tokens.count >= 2 && letters >= 4
    }
}
