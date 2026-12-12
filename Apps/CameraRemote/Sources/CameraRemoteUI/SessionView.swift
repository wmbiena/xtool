import CameraKit
import SwiftUI

struct SessionView: View {
    @Bindable var model: SessionModel
    @State private var showShots = false
    @State private var showAutomation = false
    @State private var activeDial: CameraProperty?

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width > geometry.size.height && geometry.size.width > 640
                if wide {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            LiveViewPanel(model: model)
                            dial
                            ShotStrip(model: model)
                        }
                        Divider()
                        VStack(spacing: 0) {
                            ScrollView {
                                ExposureControls(model: model, layout: .vertical, activeDial: $activeDial)
                                    .padding()
                            }
                            Divider()
                            ShutterControls(model: model)
                                .padding()
                        }
                        .frame(width: 300)
                    }
                } else {
                    VStack(spacing: 0) {
                        LiveViewPanel(model: model)
                        dial
                        ScrollView(.horizontal, showsIndicators: false) {
                            ExposureControls(model: model, layout: .horizontal, activeDial: $activeDial)
                                .padding(.horizontal)
                                .padding(.vertical, 8)
                        }
                        ShotStrip(model: model)
                        Divider()
                        ShutterControls(model: model)
                            .padding()
                    }
                }
            }
            .navigationTitle(model.info?.model ?? "Camera")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .sheet(isPresented: $showShots) {
                ShotsView(model: model)
            }
            .sheet(isPresented: $showAutomation) {
                AutomationView(model: model)
            }
        }
    }

    @ViewBuilder
    private var dial: some View {
        if let property = activeDial {
            PropertyDial(model: model, property: property, activeDial: $activeDial)
                .id(property)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Disconnect", systemImage: "xmark.circle") {
                Task { await model.disconnect() }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if let battery = model.battery {
                Label(battery, systemImage: "battery.75percent")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
            }
            if let kind = model.camera?.kind {
                Image(systemName: kind.systemImage)
                    .help("Connected over \(kind.title)")
            }
            Button("Automation", systemImage: "timer") { showAutomation = true }
            Button("Pictures", systemImage: "photo.on.rectangle") { showShots = true }
            Menu("Options", systemImage: "ellipsis.circle") {
                Toggle("Autofocus before shooting", isOn: $model.autofocusOnShutter)
                if model.capabilities.contains(.liveView) {
                    Toggle("Grid", isOn: $model.showGrid)
                    Toggle("Histogram", isOn: $model.showHistogram)
                }
                if model.capabilities.contains(.imageTransfer) {
                    Toggle("Save new pictures automatically", isOn: $model.autoSaveToLibrary)
                    Toggle("Include RAW files", isOn: $model.includeRawFiles)
                }
            }
        }
    }
}

// MARK: - Live view

struct LiveViewPanel: View {
    var model: SessionModel

    var body: some View {
        ZStack {
            Color.black
            if let frame = model.liveViewFrame {
                let aspect = CGFloat(frame.cgImage.width) / CGFloat(max(frame.cgImage.height, 1))
                Image(decorative: frame.cgImage, scale: 1)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .overlay {
                        GeometryReader { geometry in
                            ZStack(alignment: .topLeading) {
                                if model.showGrid {
                                    GridOverlay()
                                }
                                if let point = model.focusPoint {
                                    Rectangle()
                                        .stroke(.green, lineWidth: 2)
                                        .frame(width: 44, height: 44)
                                        .position(x: point.x * geometry.size.width, y: point.y * geometry.size.height)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { location in
                                let point = CGPoint(
                                    x: location.x / geometry.size.width,
                                    y: location.y / geometry.size.height
                                )
                                Task { await model.focus(at: point) }
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if model.showHistogram && !model.histogram.isEmpty {
                            HistogramView(bins: model.histogram)
                                .frame(width: 140, height: 60)
                                .padding(8)
                        }
                    }
            } else {
                placeholder
            }
        }
        .overlay(alignment: .topLeading) {
            if let status = model.automationStatus {
                Text(status)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }
        }
        .overlay(alignment: .topTrailing) {
            if model.isRecording {
                Label("REC", systemImage: "record.circle")
                    .foregroundStyle(.red)
                    .font(.callout.weight(.bold))
                    .padding(8)
            }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: model.capabilities.contains(.liveView) ? "video.slash" : "camera.shutter.button")
                .font(.system(size: 44))
            if model.capabilities.contains(.liveView) {
                Text(model.liveViewEnabled ? "Waiting for live view…" : "Live view is off")
                if !model.liveViewEnabled {
                    Button("Start Live View") { Task { await model.setLiveView(true) } }
                        .buttonStyle(.bordered)
                }
            } else {
                Text("Bluetooth remote: shutter and focus only.\nConnect over Wi-Fi or USB for live view and settings.")
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding()
    }
}

struct GridOverlay: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            for fraction in [1.0 / 3, 2.0 / 3] {
                path.move(to: CGPoint(x: size.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                path.move(to: CGPoint(x: 0, y: size.height * fraction))
                path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
            }
            context.stroke(path, with: .color(.white.opacity(0.5)), lineWidth: 0.5)
        }
        .allowsHitTesting(false)
    }
}

struct HistogramView: View {
    var bins: [Double]

    var body: some View {
        Canvas { context, size in
            guard !bins.isEmpty else { return }
            let barWidth = size.width / CGFloat(bins.count)
            var path = Path()
            for (index, value) in bins.enumerated() {
                let height = CGFloat(value) * size.height
                path.addRect(CGRect(x: CGFloat(index) * barWidth, y: size.height - height, width: barWidth, height: height))
            }
            context.fill(path, with: .color(.white.opacity(0.85)))
        }
        .padding(4)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
    }
}

// MARK: - Exposure

struct ExposureControls: View {
    enum Layout { case horizontal, vertical }

    var model: SessionModel
    var layout: Layout
    @Binding var activeDial: CameraProperty?

    private var visible: [CameraProperty] {
        CameraProperty.allCases.filter { model.properties[$0]?.value != nil }
    }

    var body: some View {
        if !model.capabilities.contains(.properties) {
            EmptyView()
        } else if layout == .horizontal {
            HStack(spacing: 10) {
                ForEach(visible) { PropertyControl(model: model, property: $0, activeDial: $activeDial) }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Exposure").font(.headline)
                ForEach(visible) { PropertyControl(model: model, property: $0, activeDial: $activeDial) }
            }
        }
    }
}

struct PropertyControl: View {
    var model: SessionModel
    var property: CameraProperty
    @Binding var activeDial: CameraProperty?

    var body: some View {
        let state = model.properties[property] ?? PropertyState()
        let value = state.value.map(CCAPI.displayValue) ?? "--"
        let isActive = activeDial == property
        Button {
            withAnimation(.snappy) { activeDial = isActive ? nil : property }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(property.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.headline.monospacedDigit())
            }
            .frame(minWidth: 64, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isActive ? AnyShapeStyle(Color.accentColor.opacity(0.25)) : AnyShapeStyle(.quaternary),
                in: RoundedRectangle(cornerRadius: 8)
            )
        }
        .buttonStyle(.plain)
        .disabled(property.isReadOnly || state.options.count < 2)
    }
}

// MARK: - Shutter

struct ShutterControls: View {
    var model: SessionModel
    @State private var focusing = false

    var body: some View {
        HStack(spacing: 20) {
            if model.capabilities.contains(.liveView) {
                Button {
                    Task { await model.setLiveView(!model.liveViewEnabled) }
                } label: {
                    Image(systemName: model.liveViewEnabled ? "video.fill" : "video.slash")
                        .font(.title2)
                        .frame(width: 48, height: 48)
                }
                .help("Live view")
            }

            if model.capabilities.contains(.halfPress) {
                Text("AF")
                    .font(.headline)
                    .frame(width: 52, height: 52)
                    .background(focusing ? Color.green.opacity(0.6) : Color.gray.opacity(0.25), in: Circle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !focusing else { return }
                                focusing = true
                                Task { await model.halfPress(true) }
                            }
                            .onEnded { _ in
                                focusing = false
                                Task { await model.halfPress(false) }
                            }
                    )
                    .help("Hold to focus (half-press)")
            }

            Button {
                Task { await model.takePicture() }
            } label: {
                ZStack {
                    Circle().fill(.white).frame(width: 72, height: 72)
                    Circle().stroke(.gray, lineWidth: 3).frame(width: 62, height: 62)
                    if model.isBusy { ProgressView() }
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .disabled(model.isBusy || model.isAutomationRunning)
            .help("Take picture (Space)")

            if model.capabilities.contains(.movie) {
                Button {
                    Task { await model.toggleRecording() }
                } label: {
                    Image(systemName: model.isRecording ? "stop.circle.fill" : "record.circle")
                        .font(.title)
                        .foregroundStyle(.red)
                        .frame(width: 48, height: 48)
                }
                .help("Start or stop movie recording")
            }
        }
        .frame(maxWidth: .infinity)
    }
}
