import SwiftUI

/// The grey accent in a colour picker: half its ink on a light page, half on a dark one.
struct GraySwatch: View {
    var body: some View {
        HStack(spacing: 0) {
            Color(KoreTokensGen.palette(.light, .gray).accent)
            Color(KoreTokensGen.palette(.dark, .gray).accent)
        }
        .clipShape(Circle())
        // Each half is lost on its own page: a hairline keeps the disc whole.
        .decoration(Circle().strokeBorder(.gray.opacity(0.35), lineWidth: 1))
    }
}
