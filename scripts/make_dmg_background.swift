// Фон вікна DMG: «перетягни Budby в Програми». Запуск: swift scripts/make_dmg_background.swift <out.png>
import AppKit
import SwiftUI

struct Background: View {
    let mint = Color(red: 0.45, green: 0.95, blue: 0.9)
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.17), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [mint.opacity(0.14), .clear], center: .init(x: 0.5, y: 0.45), startRadius: 0, endRadius: 320)
            VStack(spacing: 6) {
                Text("Budby").font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text("Перетягни Budby в Програми  ·  Drag Budby to Applications")
                    .font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.7))
            }
            .offset(y: -150)
            // стрілка між іконками (іконки ставить Finder: x 170 і 470, y 210)
            HStack(spacing: 6) {
                ForEach(0..<3) { i in
                    Circle().fill(mint.opacity(0.35 + 0.2 * Double(i))).frame(width: 7, height: 7)
                }
                Image(systemName: "chevron.right").font(.system(size: 22, weight: .heavy)).foregroundStyle(mint)
            }
            .offset(y: 10)
            Text("Перший запуск: Параметри → Конфіденційність і безпека → «Все одно відкрити»\nFirst launch: System Settings → Privacy & Security → “Open Anyway”")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                .offset(y: 165)
        }
        .frame(width: 640, height: 420)
    }
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
MainActor.assumeIsolated {
    for (scale, path) in [(1.0, out), (2.0, out.deletingPathExtension().appendingPathExtension("2x.png"))] {
        let r = ImageRenderer(content: Background())
        r.scale = scale
        if let cg = r.cgImage {
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: path)
        }
    }
}
print("OK")
