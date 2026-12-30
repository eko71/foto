import SwiftUI
import Photos

let ink = Color(red: 0.08, green: 0.31, blue: 0.29)

@main
struct FotoApp: App {
    @StateObject var store = Store()
    @Environment(\.scenePhase) var phase
    var body: some Scene {
        WindowGroup {
            Home().environmentObject(store).tint(ink)
                .task { Sound.play("intro"); await store.load() }
                .onChange(of: phase) { _, _ in store.persist() }
        }
    }
}

struct Pick: Identifiable { let id = UUID(); let cat: String? }

struct Home: View {
    @EnvironmentObject var store: Store
    @State var pick: Pick?
    @State var newName = ""
    @State var adding = false
    var body: some View {
        NavigationStack {
            List {
                if store.denied { Text("Ayarlar > Foto Temizle > Fotoğraflar bölümünden tam erişim ver.") }
                if store.scanning { ProgressView("Ayrılıyor: \(store.scanned) / \(store.assets.count)", value: Double(store.scanned), total: Double(max(store.assets.count, 1))) }
                row("Tümü", nil)
                Section("Klasörler") {
                    ForEach(store.categories, id: \.self) { c in
                        row(c, c).swipeActions {
                            if store.saved.custom.contains(c) {
                                Button("Kaldır", role: .destructive) {
                                    store.saved.custom.removeAll { $0 == c }
                                    store.saved.manual = store.saved.manual.filter { $0.value != c }
                                }
                            }
                        }
                    }
                    Button("Klasör ekle") { adding = true }
                }
                if !store.trash.isEmpty {
                    Button("Silmeyi bitir (\(store.trash.count) öğe)", role: .destructive) { store.emptyTrash() }
                }
            }
            .navigationTitle("Foto Temizle")
            // Ana menüde ekran kararmasın ve otomatik kilitlenmesin
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onChange(of: pick?.id) { _, id in UIApplication.shared.isIdleTimerDisabled = id == nil }
            .alert("Yeni klasör", isPresented: $adding) {
                TextField("Ad", text: $newName)
                Button("Ekle") {
                    if !newName.isEmpty && !store.categories.contains(newName) { store.saved.custom.append(newName) }
                    newName = ""
                }
                Button("Vazgeç", role: .cancel) {}
            }
            .fullScreenCover(item: $pick) { p in Deck(cat: p.cat) }
        }
    }
    func row(_ title: String, _ cat: String?) -> some View {
        Button { pick = Pick(cat: cat) } label: {
            HStack { Text(title).foregroundStyle(.primary); Spacer(); Text("\(store.items(cat).count)").foregroundStyle(.secondary) }
        }
    }
}

struct Thumb: View {
    let asset: PHAsset
    var fill = false
    @State var image: UIImage?
    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit) }
            else { ProgressView() }
            if asset.mediaType == .video { Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white) }
        }
        .task(id: asset.localIdentifier) {
            image = nil
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true
            let side: CGFloat = fill ? 300 : 1600
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: o) { i, _ in
                if let i { image = i }
            }
        }
    }
}

struct Deck: View {
    let cat: String?
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var list: [PHAsset] = []
    @State var index = 0
    @State var drag: CGFloat = 0
    @State var deleted: [Int] = []
    @State var kept: [Int] = []
    @State var grid = false

    var current: PHAsset? { list.indices.contains(index) ? list[index] : nil }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Kapat") { store.persist(); dismiss() }
                Spacer()
                Text(list.isEmpty ? "Boş" : "\(min(index + 1, list.count)) / \(list.count)")
                Spacer()
                Button(grid ? "Tek tek" : "Tümünü gör") { grid.toggle() }
            }.padding(.horizontal)
            if grid { gridView } else { card }
        }
        .onAppear {
            list = store.items(cat)
            index = list.firstIndex { store.saved.decisions[$0.localIdentifier] == nil } ?? 0
        }
    }
    var gridView: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.element.localIdentifier) { i, a in
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay(Thumb(asset: a, fill: true)).clipped()
                        .opacity(store.saved.decisions[a.localIdentifier] == "sil" ? 0.3 : 1)
                        .contentShape(Rectangle())
                        .onTapGesture { index = i; grid = false }
                }
            }
        }
    }
    @ViewBuilder var card: some View {
        GeometryReader { g in
            ZStack {
                Color.black.opacity(0.04)
                if let a = current {
                    Thumb(asset: a)
                        .offset(x: drag).rotationEffect(.degrees(Double(drag) / 25))
                    if abs(drag) > 30 {
                        Text(drag < 0 ? "Sil" : "Kalsın").font(.largeTitle.bold()).padding()
                            .background(drag < 0 ? Color.red : ink).foregroundStyle(.white).clipShape(Capsule())
                    }
                } else { Text("Bu klasör bitti.") }
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture()
                .onChanged { drag = $0.translation.width }
                .onEnded { v in
                    let x = v.translation.width
                    drag = 0
                    if v.startLocation.x < 40 && x > 60 { undo(&deleted) }
                    else if v.startLocation.x > g.size.width - 40 && x < -60 { undo(&kept) }
                    else if x < -100 { decide("sil") }
                    else if x > 100 { decide("tut") }
                })
        }
        if let a = current {
            let mark = store.saved.decisions[a.localIdentifier]
            Text((mark == "sil" ? "Silinecek. " : mark == "tut" ? "Tutuldu. " : "") + store.cats(a).joined(separator: ", "))
                .font(.footnote)
        }
        HStack {
            Button("Geri") { index = max(index - 1, 0) }
            Spacer()
            Button("Sil", role: .destructive) { decide("sil") }
            Spacer()
            Menu("Klasöre taşı") {
                ForEach(store.categories, id: \.self) { c in
                    Button(c) { if let a = current { store.saved.manual[a.localIdentifier] = c } }
                }
                Button("Burası iş yerim (200 m)") {
                    if let l = current?.location {
                        store.saved.workLat = l.coordinate.latitude
                        store.saved.workLon = l.coordinate.longitude
                    }
                }.disabled(current?.location == nil)
            }
            Spacer()
            Button("Kalsın") { decide("tut") }
            Spacer()
            Button("İleri") { index = min(index + 1, max(list.count - 1, 0)) }
        }.padding(.horizontal)
        HStack {
            Button("Sileni geri al") { undo(&deleted) }.disabled(deleted.isEmpty)
            Spacer()
            Button("Tutulana bak") { undo(&kept) }.disabled(kept.isEmpty)
        }.padding([.horizontal, .bottom])
    }
    func decide(_ d: String) {
        guard let a = current else { return }
        store.saved.decisions[a.localIdentifier] = d
        if d == "sil" { deleted.append(index) } else { kept.append(index) }
        Sound.play(d)
        index += 1
    }
    func undo(_ stack: inout [Int]) {
        guard let i = stack.popLast() else { return }
        store.saved.decisions[list[i].localIdentifier] = nil
        index = i
        Sound.play("geri")
    }
}
