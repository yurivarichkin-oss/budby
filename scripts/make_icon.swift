// Генерує іконку Budby (Resources/AppIcon.icns): обличчя-візор у стані «спокій» на фоні «рідкого скла».
// Запуск: swift scripts/make_icon.swift
import AppKit
import SwiftUI

/// Те саме око, що й у застосунку (спрощено: лише «усмішка»).
struct Eye: Shape {
    var smile: CGFloat
    func path(in r: CGRect) -> Path {
        var eye = Path(roundedRect: r, cornerRadius: min(r.width, r.height) / 2)
        let ell = CGRect(x: r.minX - r.width * 0.35, y: r.maxY - smile * r.height * 0.6,
                         width: r.width * 1.7, height: r.height * 1.3)
        eye = eye.subtracting(Path(ellipseIn: ell))
        return eye
    }
}

struct Icon: View {
    let s: CGFloat   // сторона
    let mint = Color(red: 0.45, green: 0.95, blue: 0.90)
    var shape: RoundedRectangle { RoundedRectangle(cornerRadius: s * 0.225, style: .continuous) }

    var body: some View {
        ZStack {
            // ── фон: світле «рідке скло» з кольоровими плямами світла всередині ──
            shape.fill(LinearGradient(colors: [Color(white: 0.34), Color(white: 0.17)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            ZStack {
                // ледь помітні відсвіти, наче крізь скло проходить світло
                Circle().fill(Color(red: 0.35, green: 0.95, blue: 0.85)).frame(width: s * 0.7)
                    .offset(x: -s * 0.3, y: s * 0.32).blur(radius: s * 0.16).opacity(0.18)
                Circle().fill(Color(red: 0.6, green: 0.6, blue: 1.0)).frame(width: s * 0.6)
                    .offset(x: s * 0.34, y: -s * 0.22).blur(radius: s * 0.16).opacity(0.14)
                Circle().fill(Color.white).frame(width: s * 0.7)
                    .offset(x: -s * 0.2, y: -s * 0.42).blur(radius: s * 0.15).opacity(0.22)
            }
            .frame(width: s, height: s)
            .clipShape(shape)
            // глибина скла: легке затемнення донизу
            shape.fill(LinearGradient(colors: [.clear, .black.opacity(0.25)],
                                      startPoint: .center, endPoint: .bottom))
            // кромка скла: яскравий відблиск зверху-зліва, м'який знизу-справа
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.12),
                                                       .white.opacity(0.04), .white.opacity(0.4)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing),
                               lineWidth: s * 0.012)
            shape.inset(by: s * 0.012).strokeBorder(.white.opacity(0.12), lineWidth: s * 0.004)

            // м'ятне сяйво довкола візора — щоб робот чітко відділявся від темного скла
            Capsule().fill(mint.opacity(0.28)).frame(width: s * 0.7, height: s * 0.4).blur(radius: s * 0.07)

            // ── візор: темне скло, що «плаває» над фоном ──
            ZStack {
                Capsule(style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.14, blue: 0.2), Color(red: 0.02, green: 0.03, blue: 0.06)],
                                         startPoint: .top, endPoint: .bottom))
                // внутрішнє світіння від очей
                Capsule(style: .continuous)
                    .fill(RadialGradient(colors: [mint.opacity(0.25), .clear], center: .center,
                                         startRadius: 0, endRadius: s * 0.3))
                // відблиск скла візора
                Capsule(style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0.0)], startPoint: .top, endPoint: .center))
                    .frame(width: s * 0.56, height: s * 0.16)
                    .offset(y: -s * 0.085)
                    .blendMode(.screen)
                Capsule(style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15), .white.opacity(0.45)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: s * 0.01)
                // очі: «спокій» — рівні світні пігулки
                HStack(spacing: s * 0.105) {
                    Capsule().frame(width: s * 0.125, height: s * 0.215)
                    Capsule().frame(width: s * 0.125, height: s * 0.215)
                }
                .foregroundStyle(mint)
                .shadow(color: mint.opacity(0.95), radius: s * 0.012)
                .shadow(color: mint.opacity(0.6), radius: s * 0.045)
            }
            .frame(width: s * 0.68, height: s * 0.38)
            .shadow(color: .black.opacity(0.5), radius: s * 0.05, y: s * 0.035)
        }
        .frame(width: s, height: s)
    }
}

@MainActor
func render(_ px: Int, to url: URL) throws {
    // стандартна сітка macOS: сам «сквиркл» займає ~80% полотна
    let inner = CGFloat(px) * 0.8
    let view = Icon(s: inner).frame(width: CGFloat(px), height: CGFloat(px))
    let r = ImageRenderer(content: view)
    r.scale = 1
    guard let cg = r.cgImage else { throw NSError(domain: "icon", code: 1) }
    let rep = NSBitmapImageRep(cgImage: cg)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let set = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try MainActor.assumeIsolated { try render(px, to: set.appendingPathComponent("icon_\(name).png")) }
}
try MainActor.assumeIsolated { try render(1024, to: root.appendingPathComponent("build/icon-preview.png")) }
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "OK: Resources/AppIcon.icns" : "iconutil failed")
