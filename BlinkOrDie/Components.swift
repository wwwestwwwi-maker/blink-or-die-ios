import SwiftUI

/// Неоновый глаз: веко закрывается по closedAmount 0...1.
struct EyeView: View {
    var color: Color
    var closedAmount: Double // 0 открыт, 1 закрыт
    var size: CGFloat = 90

    var body: some View {
        ZStack {
            // Белок / контур глаза
            EyeShape()
                .fill(Color.white.opacity(0.92))
                .frame(width: size, height: size * 0.62)
            EyeShape()
                .stroke(color, lineWidth: 3)
                .frame(width: size, height: size * 0.62)
                .shadow(color: color.opacity(0.8), radius: 8)
            // Радужка
            Circle()
                .fill(color)
                .frame(width: size * 0.36, height: size * 0.36)
                .shadow(color: color, radius: 6)
            Circle()
                .fill(Color.black)
                .frame(width: size * 0.17, height: size * 0.17)
            Circle()
                .fill(Color.white)
                .frame(width: size * 0.07, height: size * 0.07)
                .offset(x: size * 0.06, y: -size * 0.06)
            // Веко
            Rectangle()
                .fill(Theme.background)
                .frame(width: size + 6, height: size * 0.66)
                .offset(y: -size * 0.66 * CGFloat(1 - min(1, max(0, closedAmount))) + 0)
                .mask(
                    EyeShape()
                        .frame(width: size, height: size * 0.62)
                )
            // Линия закрытого глаза
            if closedAmount > 0.75 {
                Capsule()
                    .fill(color)
                    .frame(width: size * 0.8, height: 4)
                    .shadow(color: color, radius: 6)
            }
        }
        .frame(width: size, height: size * 0.66)
    }
}

struct EyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY),
                          control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.25))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY),
                          control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.25))
        path.closeSubpath()
        return path
    }
}

/// Пара анимированных глаз для главного экрана: моргают по очереди и вместе.
struct AnimatedEyesView: View {
    @State private var leftClosed: Double = 0
    @State private var rightClosed: Double = 0
    @State private var step: Int = 0
    @State private var alive: Bool = false

    var body: some View {
        HStack(spacing: 36) {
            EyeView(color: Theme.leftEye, closedAmount: leftClosed, size: 104)
            EyeView(color: Theme.rightEye, closedAmount: rightClosed, size: 104)
        }
        .onAppear {
            if !alive {
                alive = true
                scheduleBlink()
            }
        }
        .onDisappear { alive = false }
    }

    private func scheduleBlink() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
            guard alive else { return }
            step = (step + 1) % 4
            withAnimation(.easeInOut(duration: 0.09)) {
                switch step {
                case 0: leftClosed = 1
                case 1: rightClosed = 1
                case 2: leftClosed = 1; rightClosed = 1
                default: leftClosed = 1; rightClosed = 1
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (step == 3 ? 0.55 : 0.16)) {
                withAnimation(.easeInOut(duration: 0.12)) {
                    leftClosed = 0
                    rightClosed = 0
                }
                scheduleBlink()
            }
        }
    }
}

struct NeonButton: View {
    var title: String
    var systemImage: String? = nil
    var color: Color = Theme.accent
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage = systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
                    .font(.headline)
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(color.opacity(0.85))
                    .shadow(color: color.opacity(0.7), radius: 10)
            )
        }
        .buttonStyle(.plain)
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(Theme.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20)
                            .stroke(Theme.panelStroke.opacity(0.6), lineWidth: 1)
                    )
            )
    }
}

struct ArtworkView: View {
    var urlString: String
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let url = URL(string: urlString), !urlString.isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
    }

    private var placeholder: some View {
        ZStack {
            Theme.panel
            Image(systemName: "music.note")
                .foregroundColor(Theme.accent)
                .font(.system(size: size * 0.4))
        }
    }
}

struct TrackRow: View {
    var track: GameTrack
    var record: TrackRecord? = nil

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(urlString: track.artworkURL, size: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.headline)
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(track.isLocal ? "Полная песня · твой файл" : "30 сек превью Apple")
                        .font(.caption2)
                        .foregroundColor(track.isLocal ? NoteKind.hold.color : .white.opacity(0.45))
                    if let record = record {
                        Text("· рекорд \(record.bestScore) (\(record.bestRank))")
                            .font(.caption2)
                            .foregroundColor(Color(red: 1, green: 0.85, blue: 0.25))
                    }
                }
            }
            Spacer()
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundColor(Theme.accent)
        }
        .padding(.vertical, 6)
    }
}

/// Легенда типов нот.
struct NoteLegendView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            legendRow(kind: .left, text: "Голубая нота — моргни ЛЕВЫМ глазом")
            legendRow(kind: .right, text: "Розовая нота — моргни ПРАВЫМ глазом")
            legendRow(kind: .both, text: "Жёлтая нота — моргни ОБОИМИ")
            legendRow(kind: .hold, text: "Зелёная балка — зажмурься и ДЕРЖИ до «дзинь» 🔔")
        }
    }

    private func legendRow(kind: NoteKind, text: String) -> some View {
        HStack(spacing: 12) {
            if kind == .hold {
                Capsule()
                    .fill(kind.color)
                    .frame(width: 34, height: 12)
                    .shadow(color: kind.color, radius: 6)
            } else {
                Circle()
                    .fill(kind.color)
                    .frame(width: 20, height: 20)
                    .shadow(color: kind.color, radius: 6)
                    .frame(width: 34)
            }
            Text(text)
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.9))
            Spacer()
        }
    }
}
