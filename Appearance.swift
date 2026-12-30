import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum CompanionAppearance:String, CaseIterable {
    case light="Light", dark="Dark", system="System"
    var scheme:ColorScheme? {
        switch self {case .light:.light;case .dark:.dark;case .system:nil}
    }
}

enum IKAWAPalette {
    // Approved Creamy Latte, adapted from Stitch Terracotta & Olive. Dark retains the established
    // charcoal/amber identity; contrast is checked against both surfaces.
    static let background=adaptive(0xD5C1A8,0x0B0C0F)
    static let surface=adaptive(0xCDB396,0x141519)
    static let inset=adaptive(0xC3A587,0x0B0C0F)
    static let chrome=adaptive(0xDBC7AE,0x141519)
    static let ink=adaptive(0x302019,0xF5F2ED)
    static let accent=adaptive(0x6E2110,0xFFC24A)
    static let onAccent=adaptive(0xFBF9F6,0x0B0C0F)
    static let secondary=adaptive(0x324321,0x66E0B8)
    static let accentTonal=adaptive(0xC69F79,0x3C3021)
    static let secondaryTonal=adaptive(0xBFC8A4,0x243A32)
    static let tertiaryTonal=adaptive(0xB4C9CC,0x223744)
    static let tertiary=adaptive(0x003D45,0x66E0B8)
    static let outline=adaptive(0x5D483A,0x666674)
    static let muted=adaptive(0x3C2921,0xB3B4BF)
    static let chip=adaptive(0xC69F79,0x2B2B36)
    static let chartComparison=adaptive(0x003D45,0x73C4FF)
    static let chartRule=adaptive(0x3C2921,0xB3B4BF)
    static let danger=adaptive(0x751A14,0xFF9B91)

    // Stitch-approved Latte & Cocoa: exterior retains espresso text; cards invert
    // their own semantic roles without affecting search, header, sheets or filters.
    static let cardSurface=adaptive(0x664732,0x141519)
    static let cardInset=adaptive(0x533A28,0x0B0C0F)
    static let cardInk=adaptive(0xFFF8EF,0xF5F2ED)
    static let cardMuted=adaptive(0xF8EDDF,0xB3B4BF)
    static let cardAccent=adaptive(0xFFD28A,0xFFC24A)
    static let cardSecondary=adaptive(0xA5EBE3,0x66E0B8)
    static let cardOutline=adaptive(0xD1B79B,0x666674)
    static let cardSelected=adaptive(0x523C2D,0x3C3021)
    static let cardChartTemperature=adaptive(0xFFD28A,0xFFC24A)
    static let cardChartAirflow=adaptive(0xA5EBE3,0x66E0B8)
    static let cardChartComparison=adaptive(0xFFF8EF,0x73C4FF)
    static let cardChartRule=adaptive(0xF8EDDF,0xB3B4BF)

    static func adaptive(_ light:UInt32,_ dark:UInt32)->Color {
        func rgb(_ hex:UInt32)->(CGFloat,CGFloat,CGFloat) {
            (CGFloat((hex>>16)&255)/255,CGFloat((hex>>8)&255)/255,CGFloat(hex&255)/255)
        }
        #if canImport(UIKit)
        return Color(uiColor:UIColor {trait in
            let (r,g,b)=rgb(trait.userInterfaceStyle == .dark ? dark:light)
            return UIColor(red:r,green:g,blue:b,alpha:1)
        })
        #elseif canImport(AppKit)
        return Color(nsColor:NSColor(name:nil){appearance in
            let isDark=appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            let (r,g,b)=rgb(isDark ? dark:light)
            return NSColor(srgbRed:r,green:g,blue:b,alpha:1)
        })
        #else
        let (r,g,b)=rgb(light)
        return Color(red:r,green:g,blue:b)
        #endif
    }
}
