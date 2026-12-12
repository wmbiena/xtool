import CameraKit
import SwiftUI

/// The most recent pictures, below the live view.
struct ShotStrip: View {
    var model: SessionModel
    @State private var selected: Shot?

    var body: some View {
        if !model.shots.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.shots.prefix(30)) { shot in
                        ShotThumbnail(shot: shot)
                            .frame(width: 72, height: 54)
                            .onTapGesture { selected = shot }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .sheet(item: $selected) { shot in
                ShotDetailView(model: model, shot: shot)
            }
        }
    }
}

struct ShotThumbnail: View {
    var shot: Shot

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let thumbnail = shot.thumbnail {
                Image(decorative: thumbnail.cgImage, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: shot.ref.isMovie ? "film" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .bottomLeading) {
            if shot.ref.isRaw {
                Text("RAW")
                    .font(.system(size: 9, weight: .bold))
                    .padding(2)
                    .background(.black.opacity(0.6))
                    .foregroundStyle(.white)
            }
        }
        .overlay(alignment: .topTrailing) {
            if shot.savedToLibrary {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .padding(2)
            }
        }
    }
}

/// Every picture taken in this session.
struct ShotsView: View {
    var model: SessionModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Shot?

    var body: some View {
        NavigationStack {
            Group {
                if model.shots.isEmpty {
                    ContentUnavailableView(
                        "No pictures yet",
                        systemImage: "photo.on.rectangle",
                        description: Text("Pictures you take while connected show up here.")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 4)], spacing: 4) {
                            ForEach(model.shots) { shot in
                                ShotThumbnail(shot: shot)
                                    .aspectRatio(3 / 2, contentMode: .fit)
                                    .onTapGesture { selected = shot }
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .navigationTitle("Pictures (\(model.shots.count))")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $selected) { shot in
                ShotDetailView(model: model, shot: shot)
            }
        }
        #if os(macOS)
        .frame(minWidth: 600, minHeight: 450)
        #endif
    }
}

struct ShotDetailView: View {
    var model: SessionModel
    var shot: Shot
    @Environment(\.dismiss) private var dismiss
    @State private var image: DecodedImage?
    @State private var loadError: String?
    @State private var saving = false

    private var isSaved: Bool {
        model.shots.first { $0.id == shot.id }?.savedToLibrary ?? false
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image {
                    Image(decorative: image.cgImage, scale: 1)
                        .resizable()
                        .scaledToFit()
                } else if let loadError {
                    Text(loadError).foregroundStyle(.white).padding()
                } else {
                    ProgressView("Loading \(shot.ref.filename)…").tint(.white).foregroundStyle(.white)
                }
            }
            .navigationTitle(shot.ref.filename)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        saving = true
                        Task {
                            await model.saveToLibrary(shot.ref)
                            saving = false
                        }
                    } label: {
                        if saving {
                            ProgressView()
                        } else {
                            Label(isSaved ? "Saved" : "Save", systemImage: isSaved ? "checkmark" : "square.and.arrow.down")
                        }
                    }
                    .disabled(saving || isSaved)
                }
            }
        }
        .task {
            do {
                image = try await model.reviewImage(for: shot.ref)
                if image == nil { loadError = "This file can't be previewed." }
            } catch {
                loadError = error.localizedDescription
            }
        }
        #if os(macOS)
        .frame(minWidth: 700, minHeight: 500)
        #endif
    }
}
