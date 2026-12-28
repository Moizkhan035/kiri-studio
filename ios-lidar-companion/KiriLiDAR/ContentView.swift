import ARKit
import RealityKit
import RoomPlan
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var store = LocalScanStore()
    @AppStorage("kiriServerURL") private var serverURL = "http://192.168.1.42:8000"
    @AppStorage("themePreference") private var themePrefRaw = AppThemePreference.system.rawValue
    @AppStorage("useInches") private var useInches = false

    @State private var selectedTab = 0
    @State private var searchText = ""
    @State private var selectedFilter: LocalScanMode? = nil
    @State private var showObjectCapture = false
    @State private var showLiDARScanner = false
    @State private var showRoomPlanScanner = false
    @State private var showSettings = false
    @State private var showScanTips = false

    private var filteredScans: [LocalScanRecord] {
        store.scans.filter { scan in
            let matchesMode = (selectedFilter == nil || scan.mode == selectedFilter)
            let matchesQuery = searchText.trimmingCharacters(in: .whitespaces).isEmpty ||
                scan.title.localizedCaseInsensitiveContains(searchText)
            return matchesMode && matchesQuery
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

    var body: some View {
        TabView(selection: $selectedTab) {
            // TAB 1: KIRI-Style Visual 2-Column 3D Scan Library
            NavigationStack {
                VStack(spacing: 0) {
                    if !store.scans.isEmpty {
                        // Filter Chips
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                FilterChip(title: "All (\(store.scans.count))", selected: selectedFilter == nil) {
                                    selectedFilter = nil
                                }
                                ForEach(LocalScanMode.allCases) { mode in
                                    FilterChip(title: mode.shortBadge, selected: selectedFilter == mode) {
                                        selectedFilter = mode
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                    }

                    if filteredScans.isEmpty {
                        emptyLibraryView
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(filteredScans) { scan in
                                    NavigationLink(destination: ScanDetail3DView(scan: scan, store: store)) {
                                        ScanGridCard(
                                            scan: scan,
                                            thumbnailURL: store.thumbnailURL(for: scan),
                                            useInches: useInches
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            store.deleteScan(scan)
                                        } label: {
                                            Label("Delete Scan", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 24)
                        }
                    }
                }
                .background(StudioTheme.canvas.ignoresSafeArea())
                .navigationTitle("KIRI Scanner")
                .searchable(text: $searchText, prompt: "Search scans...")
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .foregroundColor(StudioTheme.secondaryText)
                        }
                    }
                }
            }
            .tabItem {
                Label("Scans", systemImage: "square.grid.2x2")
            }
            .tag(0)

            // TAB 2: 3 Standalone Offline Scan Modes + Scanning Tips
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("100% On-Device • Offline Ready")
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundColor(StudioTheme.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(StudioTheme.accent.opacity(0.14), in: Capsule())

                            Spacer()

                            Button {
                                showScanTips = true
                            } label: {
                                Label("Scan Tips", systemImage: "lightbulb")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(StudioTheme.secondaryAccent)
                            }
                        }

                        CaptureModeCard(
                            icon: "camera.viewfinder",
                            title: "Object Capture (Photogrammetry)",
                            subtitle: "Best for sharp, textured objects (shoes, figurines, gadgets). LiDAR bounding box + live coaching + multi-pass flip scan -> textured .USDZ.",
                            badge: ObjectCaptureSession.isSupported ? "Best Detail" : "iOS 17+ LiDAR"
                        ) {
                            showObjectCapture = true
                        }

                        CaptureModeCard(
                            icon: "cube.transparent",
                            title: "Colored LiDAR Scene Mesh",
                            subtitle: "Instant metric 3D room & furniture scan with live RGB vertex coloring (.PLY), adjustable range filter (1.5–5m), and torch toggle.",
                            badge: ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) ? "LiDAR + RGB" : "Pro iPhone"
                        ) {
                            showLiDARScanner = true
                        }

                        CaptureModeCard(
                            icon: "square.split.bottomrightquarter",
                            title: "Room & Floor Plan (RoomPlan)",
                            subtitle: "Captures walls, doors, windows, and furniture into a clean parametric architectural .USDZ floor plan.",
                            badge: RoomCaptureSession.isSupported ? "RoomPlan" : "LiDAR Required"
                        ) {
                            showRoomPlanScanner = true
                        }
                    }
                    .padding(16)
                }
                .background(StudioTheme.canvas.ignoresSafeArea())
                .navigationTitle("New 3D Scan")
            }
            .tabItem {
                Label("Scan", systemImage: "viewfinder.circle.fill")
            }
            .tag(1)
        }
        .tint(StudioTheme.accent)
        .fullScreenCover(isPresented: $showObjectCapture) {
            ObjectCaptureScannerView(store: store)
        }
        .fullScreenCover(isPresented: $showLiDARScanner) {
            LiDARSceneScannerView(store: store)
        }
        .fullScreenCover(isPresented: $showRoomPlanScanner) {
            RoomPlanScannerView(store: store)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Section("Studio Appearance") {
                        Picker("Theme", selection: $themePrefRaw) {
                            ForEach(AppThemePreference.allCases) { pref in
                                Text(pref.rawValue).tag(pref.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        Toggle("Display Measurements in Inches", isOn: $useInches)
                            .tint(StudioTheme.accent)
                    }

                    Section("Optional Ryzen 7 PC Sync") {
                        TextField("http://<YOUR_PC_IP>:8000", text: $serverURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Text("Not required for scanning or exporting. Only used if you optionally send a saved scan to your PC for 8K Blender Quad Retopology / FBX.")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                .navigationTitle("Studio Settings")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showSettings = false }
                    }
                }
            }
        }
        .sheet(isPresented: $showScanTips) {
            NavigationStack {
                List {
                    Section("Which Mode Should I Pick?") {
                        TipRow(title: "Small & Detailed Objects (< 1m)", detail: "Use Object Capture. Move slowly in full 360° circles and add a higher-angle pass for top detail.")
                        TipRow(title: "Rooms, Furniture & Cars (> 1m)", detail: "Use Colored LiDAR Scene with Max Range around 3.0–3.5m. Turn on Torch in dim corners.")
                        TipRow(title: "Architectural Floor Plans", detail: "Use RoomPlan to automatically detect walls, doors, windows, and furniture.")
                    }
                    Section("Pro Quality Checklist") {
                        TipRow(title: "Soft, Even Lighting", detail: "Avoid harsh direct sunlight or dark shadows. Overcast daylight or diffused indoor lighting yields the cleanest textures.")
                        TipRow(title: "Shiny / Glass / Matte Black", detail: "LiDAR & photogrammetry struggle on mirrors and clear glass. Dusting shiny props lightly with removable matte spray dramatically improves results.")
                        TipRow(title: "Clean Up After Scanning", detail: "Open any scan and tap Crop -> Floor Cut to slice away the table or floor cleanly before exporting.")
                    }
                }
                .navigationTitle("3D Scanning Guide")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Got It") { showScanTips = false }
                    }
                }
            }
        }
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 14) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 46))
                .foregroundColor(StudioTheme.accent)
            Text(store.scans.isEmpty ? "No 3D Scans Yet" : "No Matching Scans")
                .font(.title3.weight(.bold))
                .foregroundColor(StudioTheme.primaryText)
            Text("Scan detailed textured objects, colored LiDAR scenes, or room floor plans 100% offline on your iPhone 13 Pro Max.")
                .font(.subheadline)
                .foregroundColor(StudioTheme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button {
                selectedTab = 1
            } label: {
                Label("Start First 3D Scan", systemImage: "plus")
                    .fontWeight(.bold)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(StudioTheme.accent)
                    .foregroundColor(StudioTheme.accentInk)
                    .cornerRadius(10)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? StudioTheme.accent : StudioTheme.surface, in: Capsule())
                .foregroundColor(selected ? StudioTheme.accentInk : StudioTheme.secondaryText)
                .overlay(
                    Capsule().stroke(selected ? Color.clear : StudioTheme.border, lineWidth: 1)
                )
        }
    }
}

private struct ScanGridCard: View {
    let scan: LocalScanRecord
    let thumbnailURL: URL?
    let useInches: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if let url = thumbnailURL, let uiImg = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 124)
                        .clipped()
                } else {
                    ZStack {
                        Color(red: 0.11, green: 0.13, blue: 0.16)
                        Image(systemName: scan.mode.systemIcon)
                            .font(.largeTitle)
                            .foregroundColor(StudioTheme.accent.opacity(0.8))
                    }
                    .frame(height: 124)
                }

                Text(scan.mode.shortBadge)
                    .font(.caption2.monospaced().weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .foregroundColor(.white)
                    .padding(8)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(scan.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(StudioTheme.primaryText)
                    .lineLimit(1)

                Text(scan.formattedDimensions(useInches: useInches))
                    .font(.caption2.monospaced())
                    .foregroundColor(StudioTheme.secondaryText)
                    .lineLimit(1)

                HStack {
                    Text(".\(scan.fileExtension)")
                    Spacer()
                    Text(scan.formattedSize)
                }
                .font(.caption2.monospaced())
                .foregroundColor(StudioTheme.secondaryText.opacity(0.85))
                .padding(.top, 2)
            }
            .padding(10)
        }
        .background(StudioTheme.surface)
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(StudioTheme.border, lineWidth: 1)
        )
    }
}

private struct CaptureModeCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let badge: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundColor(StudioTheme.accent)
                    Text(title)
                        .font(.headline)
                        .foregroundColor(StudioTheme.primaryText)
                    Spacer()
                    Text(badge)
                        .font(.caption2.monospaced().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StudioTheme.accent.opacity(0.14))
                        .foregroundColor(StudioTheme.accent)
                        .cornerRadius(6)
                }
                Text(subtitle)
                    .font(.footnote)
                    .foregroundColor(StudioTheme.secondaryText)
                    .multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudioTheme.surface)
            .cornerRadius(14)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(StudioTheme.border, lineWidth: 1)
            )
        }
    }
}

private struct TipRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.bold))
            Text(detail).font(.footnote).foregroundColor(.secondary)
        }
        .padding(.vertical, 2)
    }
}
