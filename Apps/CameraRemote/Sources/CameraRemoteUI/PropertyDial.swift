import CameraKit
import SwiftUI

/// A horizontal ruler you slide to pick a value, like a camera's command dial.
/// The value under the center mark is sent to the camera once the dial settles.
struct PropertyDial: View {
    var model: SessionModel
    var property: CameraProperty
    @Binding var activeDial: CameraProperty?

    @State private var centered: String?
    @State private var commitTask: Task<Void, Never>?

    private static let tickWidth: CGFloat = 66

    private var state: PropertyState { model.properties[property] ?? PropertyState() }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(property.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(CCAPI.displayValue(centered ?? state.value ?? "--"))
                    .font(.title3.monospacedDigit().weight(.bold))
                Spacer()
                stepButton(-1, systemImage: "minus")
                stepButton(1, systemImage: "plus")
                Button {
                    withAnimation(.snappy) { activeDial = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            ruler
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .onAppear { centered = state.value }
        .onChange(of: state.value) { _, newValue in
            // Follow changes made on the camera itself, unless the user is mid-turn.
            if commitTask == nil { centered = newValue }
        }
        .onChange(of: centered) { _, newValue in
            scheduleCommit(newValue)
        }
    }

    private var ruler: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(state.options, id: \.self) { option in
                        let selected = option == centered
                        VStack(spacing: 3) {
                            Rectangle()
                                .fill(selected ? Color.yellow : Color.secondary)
                                .frame(width: selected ? 3 : 1.5, height: selected ? 16 : 9)
                            Text(CCAPI.displayValue(option))
                                .font(.caption.monospacedDigit())
                                .fontWeight(selected ? .bold : .regular)
                                .foregroundStyle(selected ? .primary : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(width: Self.tickWidth)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.snappy) { centered = option } }
                        .id(option)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, max(0, (geometry.size.width - Self.tickWidth) / 2), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centered, anchor: .center)
            .overlay(alignment: .top) {
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.yellow)
                    .offset(y: -7)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 42)
    }

    private func stepButton(_ delta: Int, systemImage: String) -> some View {
        Button {
            let options = state.options
            guard let current = centered, let index = options.firstIndex(of: current) else { return }
            let next = min(max(index + delta, 0), options.count - 1)
            withAnimation(.snappy) { centered = options[next] }
        } label: {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(.quaternary, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func scheduleCommit(_ value: String?) {
        commitTask?.cancel()
        guard let value, value != state.value else {
            commitTask = nil
            return
        }
        commitTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await model.set(property, to: value)
            commitTask = nil
        }
    }
}
