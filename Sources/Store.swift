import SwiftUI
import Photos
import Vision
import AVFoundation
import CoreLocation

let builtIn = ["İnsanlar", "Manzara", "Binalar", "Borular / Tesisat", "İş Yeri", "Belgeler", "Ekran Görüntüleri", "Videolar", "Diğer"]

enum Sound {
    static var players: [String: AVAudioPlayer] = [:]
    static func play(_ name: String) {
        // Tarama sürerken ses oturumu arka plan modunda kalmalı
        if !KeepAlive.active { try? AVAudioSession.sharedInstance().setCategory(.ambient) }
        if players[name] == nil, let url = Bundle.main.url(forResource: name, withExtension: "wav") {
            players[name] = try? AVAudioPlayer(contentsOf: url)
        }
        players[name]?.currentTime = 0
        players[name]?.play()
    }
}

struct Saved: Codable {
    var auto: [String: [String]] = [:]
    var manual: [String: String] = [:]
    var decisions: [String: String] = [:]
    var custom: [String] = []
    var workLat: Double?
    var workLon: Double?
}

@MainActor
final class Store: ObservableObject {
    @Published var assets: [PHAsset] = []
    @Published var saved = Saved() { didSet { dirty = true } }
    @Published var scanned = 0
    @Published var scanning = false
    @Published var denied = false
    private var dirty = false

    init() {
        if let d = UserDefaults.standard.data(forKey: "s"), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s }
    }
    func persist() {
        guard dirty, let d = try? JSONEncoder().encode(saved) else { return }
        UserDefaults.standard.set(d, forKey: "s")
        dirty = false
    }
    var categories: [String] { builtIn + saved.custom }

    func load() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        denied = !(status == .authorized || status == .limited)
        if denied { return }
        reload()
        await scan()
    }
    func reload() {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var list: [PHAsset] = []
        PHAsset.fetchAssets(with: o).enumerateObjects { a, _, _ in list.append(a) }
        assets = list
    }
    func scan() async {
        if scanning { return }
        scanning = true
        KeepAlive.start()
        scanned = 0
        var batch: [String: [String]] = [:]
        for a in assets {
            if saved.auto[a.localIdentifier] == nil {
                let r = await Task.detached(priority: .utility) { classify(a) }.value
                if let r { batch[a.localIdentifier] = r }
            }
            scanned += 1
            if batch.count >= 40 { saved.auto.merge(batch) { _, n in n }; batch = [:]; persist() }
        }
        saved.auto.merge(batch) { _, n in n }
        persist()
        scanning = false
        KeepAlive.stop()
    }
    func cats(_ a: PHAsset) -> [String] {
        if let m = saved.manual[a.localIdentifier] { return [m] }
        var c = saved.auto[a.localIdentifier] ?? []
        if a.mediaType == .video { c.append("Videolar") }
        if a.mediaSubtypes.contains(.photoScreenshot) { c.append("Ekran Görüntüleri") }
        if let la = saved.workLat, let lo = saved.workLon, let l = a.location,
           l.distance(from: CLLocation(latitude: la, longitude: lo)) < 200 { c.append("İş Yeri") }
        return c.isEmpty ? ["Diğer"] : c
    }
    func items(_ cat: String?) -> [PHAsset] {
        guard let cat else { return assets }
        return assets.filter { cats($0).contains(cat) }
    }
    var trash: [PHAsset] { assets.filter { saved.decisions[$0.localIdentifier] == "sil" } }
    func emptyTrash() {
        let list = trash
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(list as NSArray)
        }) { ok, _ in
            guard ok else { return }
            Task { @MainActor in
                for a in list { self.saved.decisions[a.localIdentifier] = nil }
                self.reload()
                self.persist()
            }
        }
    }
}

// nil: görsel telefonda okunamadı, sonra tekrar denenir
func classify(_ a: PHAsset) -> [String]? {
    if a.mediaType != .image || a.mediaSubtypes.contains(.photoScreenshot) { return [] }
    let o = PHImageRequestOptions()
    o.isSynchronous = true
    o.deliveryMode = .highQualityFormat
    var img: CGImage?
    PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 600, height: 600), contentMode: .aspectFit, options: o) { i, _ in img = i?.cgImage }
    guard let img else { return nil }
    let face = VNDetectFaceRectanglesRequest()
    let human = VNDetectHumanRectanglesRequest()
    let label = VNClassifyImageRequest()
    let requests: [VNRequest] = [face, human, label]
    do { try VNImageRequestHandler(cgImage: img).perform(requests) } catch {
        // Ekran kilitliyken grafik işlemci kullanılamayabilir: yalnızca işlemciyle tekrar dene
        requests.forEach { $0.usesCPUOnly = true }
        do { try VNImageRequestHandler(cgImage: img).perform(requests) } catch { return nil }
    }
    let words = Set((label.results ?? []).filter { $0.confidence > 0.3 }.map { $0.identifier })
    func has(_ k: [String]) -> Bool { words.contains { w in k.contains { w.contains($0) } } }
    var c: [String] = []
    if !(face.results ?? []).isEmpty || !(human.results ?? []).isEmpty || has(["people"]) { c.append("İnsanlar") }
    if has(["document", "receipt", "printed_page", "handwriting"]) { c.append("Belgeler") }
    if has(["building", "skyscraper", "house", "architecture"]) { c.append("Binalar") }
    if !c.contains("İnsanlar") && has(["mountain", "beach", "forest", "sunset", "landscape", "sky", "lake", "waterfall", "shore"]) { c.append("Manzara") }
    if has(["pipe", "plumbing"]) { c.append("Borular / Tesisat") }
    return c
}
