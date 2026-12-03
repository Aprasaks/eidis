import AppKit
import CoreText
import SwiftUI

/// EIDIS 전체 글꼴: 온글잎 대롱체 (Ownglyph_daelong-Rg).
/// 파일은 EIDISRoom 폴더에 같이 들어가고, 처음 쓰일 때 앱 안에서만 등록된다.
/// 대롱체에 없는 글자는 macOS가 시스템 글꼴로 알아서 채운다.
enum EidisFont {
    static let postScriptName = "Ownglyph_daelong-Rg"

    static let registered: Bool = {
        guard let url = Bundle.main.url(forResource: "OwnglyphDaelong-Rg", withExtension: "ttf",
                                        subdirectory: "EIDISRoom") else { return false }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return NSFont(name: postScriptName, size: 12) != nil
    }()

    static func ns(size: CGFloat) -> NSFont {
        _ = registered
        return NSFont(name: postScriptName, size: size) ?? .systemFont(ofSize: size)
    }

    /// macOS 기본 글자 크기와 맞춘 값.
    static func size(of style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 26
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline, .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        case .footnote, .caption: return 10
        case .caption2: return 10
        @unknown default: return 13
        }
    }
}

extension Font {
    /// `.system(size:weight:design:)` 자리에 쓰는 대롱체. 굵기·서체 종류는 대롱체가 한 벌뿐이라 무시한다.
    static func eidis(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        _ = EidisFont.registered
        return .custom(EidisFont.postScriptName, size: size)
    }

    /// `.caption`, `.headline` 같은 이름 있는 크기 자리에 쓰는 대롱체.
    static func eidis(_ style: Font.TextStyle) -> Font {
        _ = EidisFont.registered
        return .custom(EidisFont.postScriptName, size: EidisFont.size(of: style), relativeTo: style)
    }
}
