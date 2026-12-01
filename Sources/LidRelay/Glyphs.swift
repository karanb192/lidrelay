import SwiftUI

/// Top view of the keyboard. Rows light from the top as it arrives.
struct KeyboardGlyph: View {
    var litRows: Int

    private func key(_ row: Int, width: CGFloat? = nil) -> some View {
        RoundedRectangle(cornerRadius: 0.9, style: .continuous)
            .fill(Color.white.opacity(row < litRows ? 0.95 : 0.26))
            .frame(width: width, height: 2.8)
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 1.6) { ForEach(0..<10, id: \.self) { _ in key(0) } }
            HStack(spacing: 1.6) { ForEach(0..<10, id: \.self) { _ in key(1) } }
            HStack(spacing: 1.6) {
                key(2, width: 3.4)
                key(2, width: 3.4)
                key(2)
                key(2, width: 3.4)
                key(2, width: 3.4)
            }
        }
        .padding(.horizontal, 4.5)
        .frame(width: 50, height: 21)
        .overlay(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(Color.white.opacity(litRows > 0 ? 0.9 : 0.42), lineWidth: 1.2)
        )
    }
}

/// Top view of the mouse: one smooth shell, as the real one has no visible buttons.
struct MouseGlyph: View {
    var lit: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
            .fill(Color.white.opacity(lit ? 0.16 : 0))
            .overlay(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(lit ? 0.9 : 0.42), lineWidth: 1.2)
            )
            .frame(width: 13, height: 21)
    }
}

/// Top view of the trackpad: a plain slab, wider than it is deep.
struct TrackpadGlyph: View {
    var lit: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
            .fill(Color.white.opacity(lit ? 0.16 : 0))
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(lit ? 0.9 : 0.42), lineWidth: 1.2)
            )
            .frame(width: 28, height: 21)
    }
}
