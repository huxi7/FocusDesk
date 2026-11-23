/**
 * [INPUT]: 依赖 CelebrationAnimation 帧与 FocusDesign 的系统强调色和圆章尺寸。
 * [OUTPUT]: 提供达成圆章 CelebrationEmblem：画环、填实、白色对勾与单次细波纹。
 * [POS]: 无状态渲染器。完成帧是实心强调色圆章加白色对勾，与菜单栏目标环达成时变实心同义。
 *        圆环与圆章共用外缘：环线向内加粗直到实心，外径不变。
 *        质感只来自系统标准明暗过渡与一层静态软影，不使用光点或动态背景。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CelebrationEmblem: View {
    private typealias Style = FocusDesign.CelebrationStyle
    let frame: CelebrationAnimation.Frame

    var body: some View {
        ZStack {
            ZStack {
                if frame.fill < 1 {
                    Circle().strokeBorder(.quaternary, lineWidth: Style.ringLineWidth)
                    // 路径内缩半个线宽，画环阶段的外缘与圆章外缘重合。
                    Circle().inset(by: Style.ringLineWidth / 2).trim(from: 0, to: frame.ring)
                        .stroke(Style.accent, style: StrokeStyle(lineWidth: Style.ringLineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                if frame.fill > 0 {
                    // 系统为强调色给出的标准明暗过渡与一层同色软影，圆章略微离开玻璃；二者都是静态的。
                    Circle().strokeBorder(Style.accent.gradient, lineWidth: Style.ringLineWidth
                        + (Style.sealDiameter / 2 - Style.ringLineWidth) * frame.fill)
                        .shadow(color: Style.accent.opacity(Style.sealShadowOpacity * frame.fill),
                                radius: Style.sealShadowRadius, y: Style.sealShadowOffset)
                }
                CelebrationCheckmark().trim(from: 0, to: frame.check)
                    .stroke(Style.onAccent, style: StrokeStyle(lineWidth: Style.checkLineWidth, lineCap: .round, lineJoin: .round))
                    .frame(width: Style.checkSide, height: Style.checkSide)
                    .scaleEffect(frame.checkScale)
            }
            .frame(width: Style.sealDiameter, height: Style.sealDiameter)
            .scaleEffect(frame.scale)
            Circle().stroke(Style.accent, lineWidth: 1)
                .frame(width: Style.sealDiameter + (Style.symbolSide - Style.sealDiameter - 2) * frame.ripple,
                       height: Style.sealDiameter + (Style.symbolSide - Style.sealDiameter - 2) * frame.ripple)
                .opacity(frame.rippleOpacity)
        }
    }
}

/// 一条连续路径让对勾沿笔画顺序出现。短笔与长笔约为 1 比 2，重心落在圆章中心。
private struct CelebrationCheckmark: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.54))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.4, y: rect.minY + rect.height * 0.78))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.24))
        }
    }
}
