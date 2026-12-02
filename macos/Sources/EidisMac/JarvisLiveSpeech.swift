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
