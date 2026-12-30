import Foundation
import AVFoundation
import CoreText
import MediaPlayer
import SwiftUI

// الحفظ: سورة البقرة بصفحات المصحف، ومقطع من ملف الصوت يعيد نفسه بالخلفية.

/// سطر من المصحف
struct MushafLine: Identifiable {
    enum Kind { case surah, basmala, text }
    /// كلام آية وحدة داخل السطر، ورقمها إذا خلصت هني
    struct Run { let ayah: Int; let text: String; let mark: String? }
    let id: String
    let kind: Kind
    let runs: [Run]
}

struct MushafPage: Identifiable {
    let id: Int
    /// عرض السطر كامل على حجم خط 1
    let k: CGFloat
    let lines: [MushafLine]
    let ayahs: ClosedRange<Int>
}

struct HifzPart: Identifiable, Equatable {
    let id: String
    let title: String
    let from: Int
    let to: Int
    var range: String { from == to ? "الآية \(from)" : "\(from) لين \(to)" }
}

enum HifzKind: Int, CaseIterable {
    case quarters, pages, mine, custom
    var title: String { ["أرباع", "صفحات", "تقسيماتي", "مخصص"][rawValue] }
}

@MainActor
final class HifzStore: ObservableObject {
    static let shared = HifzStore()

    let pages: [MushafPage]
    /// نهاية كل آية بالثواني بملف الصوت (0 = البسملة)
    @Published private(set) var ends: [Int: Double] = [:]
    @Published private(set) var mine: [HifzPart] = []
    @Published private(set) var kind: HifzKind = .quarters
    @Published private(set) var part: HifzPart
    @Published var hidden = false

    /// آخر آية وقتها موجود
    var last: Int {
        var a = 0
        while ends[a + 1] != nil { a += 1 }
        return a
    }

    private static let quarterStarts = [1, 26, 44, 60, 75, 92, 106, 124, 142, 158, 177, 189, 203, 219, 233, 243, 253, 263, 272, 283, 287]
    private static var cache: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hifz.json")
    }

    private init() {
        pages = Self.loadPages()
        part = HifzPart(id: "q0", title: "", from: 1, to: 25)
        if let u = Bundle.main.url(forResource: "baqarah-ends", withExtension: "json"), let d = try? Data(contentsOf: u),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            ends = Self.parseEnds(o)
        }
        if let d = try? Data(contentsOf: Self.cache), let o = try? JSONSerialization.jsonObject(with: d) { apply(o) }
        let u = UserDefaults.standard
        let k = HifzKind(rawValue: u.integer(forKey: "hifz.kind")) ?? .quarters
        let id = u.string(forKey: "hifz.part") ?? "q0"
        let from = u.integer(forKey: "hifz.from"), to = u.integer(forKey: "hifz.to")
        kind = k
        if k == .custom, from >= 1, to >= from, ends[to] != nil {
            part = Self.custom(from, to)
        } else {
            part = parts(k).first { $0.id == id } ?? parts(.quarters).first ?? part
            if !parts(k).contains(part) { kind = .quarters }
        }
    }

    static func custom(_ from: Int, _ to: Int) -> HifzPart { HifzPart(id: "c", title: "مخصص", from: from, to: to) }

    /// التقسيمات اللي وقتها كامل
    func parts(_ k: HifzKind) -> [HifzPart] {
        let top = last
        switch k {
        case .quarters:
            let s = Self.quarterStarts
            return (0..<(s.count - 1)).filter { s[$0 + 1] - 1 <= top }.map {
                HifzPart(id: "q\($0)", title: "الحزب \($0 / 4 + 1) · الربع \($0 % 4 + 1)", from: s[$0], to: s[$0 + 1] - 1)
            }
        case .pages:
            return pages.filter { $0.ayahs.upperBound <= top }.map {
                HifzPart(id: "p\($0.id)", title: "صفحة \($0.id)", from: $0.ayahs.lowerBound, to: $0.ayahs.upperBound)
            }
        case .mine: return mine.filter { $0.to <= top }
        case .custom: return []
        }
    }

    func select(_ p: HifzPart, _ k: HifzKind) {
        kind = k
        part = p
        let u = UserDefaults.standard
        u.set(k.rawValue, forKey: "hifz.kind")
        u.set(p.id, forKey: "hifz.part")
        u.set(p.from, forKey: "hifz.from")
        u.set(p.to, forKey: "hifz.to")
    }

    /// المقطع اللي قبله أو بعده بنفس التقسيمة
    func neighbor(_ d: Int) -> HifzPart? {
        let l = parts(kind)
        guard let i = l.firstIndex(where: { $0.id == part.id }), l.indices.contains(i + d) else { return nil }
        return l[i + d]
    }

    func pages(of p: HifzPart) -> [MushafPage] { pages.filter { $0.ayahs.overlaps(p.from...p.to) } }

    /// وقت المقطع بالملف: من قبل أول حرف بشوي، لين قبل أول حرف من الآية اللي بعده
    func times(_ p: HifzPart) -> (Double, Double)? {
        guard let e = ends[p.to] else { return nil }
        let s = p.from == 1 ? 0.4 : (ends[p.from - 1] ?? 0) - 0.05
        return e - 0.04 > s ? (s, e - 0.04) : nil
    }

    func ayah(at t: Double, in p: HifzPart) -> Int {
        for a in p.from...p.to where t < (ends[a] ?? 0) - 0.03 { return a }
        return p.to
    }

    /// أول كم كلمة من الآية، بخط صفحتها
    func opening(_ ayah: Int, words: Int = 5) -> (String, Int)? {
        guard let p = pages.first(where: { $0.ayahs.contains(ayah) }) else { return nil }
        let t = p.lines.flatMap(\.runs).filter { $0.ayah == ayah }.map(\.text).joined()
        return (String(t.prefix(words)), p.id)
    }

    // MARK: البيانات

    func refresh() async {
        guard !Snap.on, let o = try? await LifeSync.rpc("hifz_get", ["p_key": DeviceKey.get()]) else { return }
        apply(o)
        if JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) {
            try? d.write(to: Self.cache, options: .atomic)
        }
    }

    private func apply(_ o: Any) {
        guard let o = o as? [String: Any] else { return }
        if let e = o["ends"] as? [String: Any] {
            let x = Self.parseEnds(e)
            if !x.isEmpty, x != ends { ends = x }
        }
        if let l = o["parts"] as? [[String: Any]] {
            let x: [HifzPart] = l.compactMap { r in
                guard let id = (r["id"] as? NSNumber)?.intValue, let f = (r["from"] as? NSNumber)?.intValue,
                      let t = (r["to"] as? NSNumber)?.intValue, f >= 1, t >= f else { return nil }
                let n = (r["name"] as? String) ?? ""
                return HifzPart(id: "m\(id)", title: n.isEmpty ? "البقرة" : n, from: f, to: t)
            }
            if x != mine { mine = x }
        }
    }

    private static func parseEnds(_ o: [String: Any]) -> [Int: Double] {
        var r: [Int: Double] = [:]
        for (k, v) in o { if let a = Int(k), let t = (v as? NSNumber)?.doubleValue { r[a] = t } }
        return r
    }

    private static func loadPages() -> [MushafPage] {
        guard let u = Bundle.main.url(forResource: "baqarah-pages", withExtension: "json"), let d = try? Data(contentsOf: u),
              let l = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        return l.compactMap { o in
            guard let p = (o["p"] as? NSNumber)?.intValue, let k = (o["k"] as? NSNumber)?.doubleValue,
                  let ls = o["l"] as? [Any] else { return nil }
            var lo = 999, hi = 0
            let lines = ls.enumerated().map { i, x -> MushafLine in
                let id = "\(p)-\(i)"
                guard let runs = x as? [[Any]] else {
                    return MushafLine(id: id, kind: (x as? String) == "basmala" ? .basmala : .surah, runs: [])
                }
                return MushafLine(id: id, kind: .text, runs: runs.compactMap { r in
                    guard let a = (r.first as? NSNumber)?.intValue, r.count > 1, let t = r[1] as? String else { return nil }
                    lo = min(lo, a)
                    hi = max(hi, a)
                    return MushafLine.Run(ayah: a, text: t, mark: r.count > 2 ? r[2] as? String : nil)
                })
            }
            guard lo <= hi else { return nil }
            return MushafPage(id: p, k: CGFloat(k), lines: lines, ayahs: lo...hi)
        }
    }

    // MARK: خط كل صفحة

    private var fonts: [Int: String] = [:]

    func font(page: Int, size: CGFloat) -> Font {
        if fonts[page] == nil, let u = Bundle.main.url(forResource: String(format: "QCF2%03d", page), withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
            if let ds = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor], let f = ds.first,
               let n = CTFontDescriptorCopyAttribute(f, kCTFontNameAttribute) as? String {
                fonts[page] = n
            }
        }
        return .custom(fonts[page] ?? "", fixedSize: size)
    }
}

/// مكان التشغيل، بروحه عشان المصحف ما ينرسم من جديد كل شوي
@MainActor
final class HifzClock: ObservableObject {
    @Published var pos: Double = 0
    @Published var rep = 0
    /// بالسكتة بين الإعادات
    @Published var silent = false
}

/// مشغل المقطع: محرك صوت يضل شغال بالخلفية، والإعادات وراه بعض بدون فراغ
@MainActor
final class HifzPlayer: ObservableObject {
    static let shared = HifzPlayer()

    let clock = HifzClock()
    @Published private(set) var playing = false
    @Published private(set) var ayah = 0
    @Published private(set) var problem: String?
    /// 0 = بدون نهاية
    @Published private(set) var reps = UserDefaults.standard.integer(forKey: "hifz.reps")
    /// ثواني، و-1 = بقد المقطع
    @Published private(set) var gap = UserDefaults.standard.integer(forKey: "hifz.gap")

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var part: HifzPart?
    private var segStart: AVAudioFramePosition = 0
    private var segLen: AVAudioFramePosition = 0
    private var gapLen: AVAudioFramePosition = 0
    private var head: AVAudioPCMBuffer?
    private var tail: AVAudioPCMBuffer?
    private var second: AVAudioPCMBuffer?
    private var gen = 0
    private var base: AVAudioFramePosition = 0
    private var elapsed: AVAudioFramePosition = 0
    private var timer: Timer?
    private var resumeAfterCall = false

    private var rate: Double { file?.processingFormat.sampleRate ?? 44100 }
    private var cycle: AVAudioFramePosition { segLen + gapLen }
    var length: Double { Double(segLen) / rate }

    private init() {
        let c = NotificationCenter.default
        c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            let type = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let opt = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in HifzPlayer.shared.interrupted(type, opt) }
        }
        c.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            // شال السماعة: يوقف مثل أي برنامج صوت
            let why = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard why == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in HifzPlayer.shared.pause() }
        }
        c.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            Task { @MainActor in
                let p = HifzPlayer.shared
                if p.playing, !p.engine.isRunning { p.start(at: p.elapsed) }
            }
        }
        let r = MPRemoteCommandCenter.shared()
        func on(_ c: MPRemoteCommand, _ f: @escaping @MainActor () -> Void) {
            c.addTarget { _ in
                Task { @MainActor in f() }
                return .success
            }
        }
        on(r.playCommand) { HifzPlayer.shared.play() }
        on(r.pauseCommand) { HifzPlayer.shared.pause() }
        on(r.togglePlayPauseCommand) { HifzPlayer.shared.toggle() }
        on(r.nextTrackCommand) { HifzPlayer.shared.step(1) }
        on(r.previousTrackCommand) { HifzPlayer.shared.step(-1) }
    }

    // MARK: الأوامر

    /// يجهز المقطع المختار، ويكمل تشغيل إذا كان شغال
    func load(_ p: HifzPart, play go: Bool? = nil) {
        guard p != part || segLen == 0 else {
            if go == true { play() }
            return
        }
        let was = playing
        halt()
        part = p
        elapsed = 0
        problem = nil
        clock.pos = 0
        clock.rep = 0
        clock.silent = false
        ayah = 0
        guard prepare(p) else { return }
        if go ?? was { play() }
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        if segLen == 0 { load(HifzStore.shared.part) }
        guard segLen > 0, !playing else { return }
        start(at: elapsed)
    }

    func pause() {
        guard playing else { return }
        tick()
        halt()
        showNow()
    }

    func restart() {
        elapsed = 0
        if playing { start(at: 0) } else { tick() }
    }

    /// لأول المقطع، وإذا انت بأوله: اللي قبله
    func step(_ d: Int) {
        if d < 0, Double(elapsed % max(cycle, 1)) / rate > 3 || HifzStore.shared.neighbor(-1) == nil { return restart() }
        guard let p = HifzStore.shared.neighbor(d) else { return }
        HifzStore.shared.select(p, HifzStore.shared.kind)
        load(p)
    }

    func seek(_ x: Double) {
        guard segLen > 0 else { return }
        let rep = elapsed / max(cycle, 1)
        elapsed = rep * cycle + AVAudioFramePosition(Double(segLen) * min(max(x, 0), 0.999))
        if playing { start(at: elapsed) } else { tick() }
    }

    func setReps(_ n: Int) {
        reps = n
        UserDefaults.standard.set(n, forKey: "hifz.reps")
        // العد يبدأ من جديد من نفس المكان
        elapsed %= max(cycle, 1)
        if playing { start(at: elapsed) } else { tick() }
    }

    func setGap(_ s: Int) {
        let rep = elapsed / max(cycle, 1), pos = min(elapsed % max(cycle, 1), max(segLen - 1, 0))
        gap = s
        UserDefaults.standard.set(s, forKey: "hifz.gap")
        measureGap()
        elapsed = rep * cycle + pos
        if playing { start(at: elapsed) } else { tick() }
    }

    // MARK: التجهيز

    static var audioURL: URL? { Bundle.main.url(forResource: "baqarah", withExtension: "m4a") }

    private func prepare(_ p: HifzPart) -> Bool {
        segLen = 0
        guard let (s, e) = HifzStore.shared.times(p) else { problem = "وقت هالآيات مو جاهز"; return false }
        guard let u = Self.audioURL else { problem = "ملف الصوت مو موجود بهالنسخة"; return false }
        do {
            if file == nil {
                let f = try AVAudioFile(forReading: u)
                file = f
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: f.processingFormat)
                second = Self.silence(f.processingFormat, AVAudioFrameCount(f.processingFormat.sampleRate))
            }
            guard let f = file else { return false }
            let from = AVAudioFramePosition(s * rate), to = min(AVAudioFramePosition(e * rate), f.length)
            guard to - from > AVAudioFramePosition(rate / 2) else { problem = "وقت هالآيات مو مضبوط"; return false }
            // أول المقطع وآخره يدخلون ويطلعون بهدوء، عشان ما تنسمع طقة
            let r = try AVAudioFile(forReading: u)
            head = try Self.piece(r, from, AVAudioFrameCount(rate * 0.04), rise: true)
            let n = AVAudioFrameCount(rate * 0.1)
            tail = try Self.piece(r, to - AVAudioFramePosition(n), n, rise: false)
            segStart = from
            segLen = to - from
            measureGap()
            return true
        } catch {
            problem = "ما قدر يفتح ملف الصوت"
            file = nil
            return false
        }
    }

    private func measureGap() {
        gapLen = gap < 0 ? AVAudioFramePosition((length.rounded(.up)) * rate) : AVAudioFramePosition(Double(gap) * rate)
    }

    private static func silence(_ f: AVAudioFormat, _ n: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: n) else { return nil }
        b.frameLength = n
        if let d = b.floatChannelData { for c in 0..<Int(f.channelCount) { d[c].update(repeating: 0, count: Int(n)) } }
        return b
    }

    private static func piece(_ f: AVAudioFile, _ at: AVAudioFramePosition, _ n: AVAudioFrameCount, rise: Bool) throws -> AVAudioPCMBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n) else { return nil }
        f.framePosition = at
        try f.read(into: b, frameCount: n)
        let len = Int(b.frameLength)
        if let d = b.floatChannelData {
            for c in 0..<Int(f.processingFormat.channelCount) {
                for i in 0..<len {
                    let x = Float(i) / Float(max(len - 1, 1))
                    d[c][i] *= rise ? x : 1 - x
                }
            }
        }
        return b
    }

    // MARK: التشغيل

    private func start(at e: AVAudioFramePosition) {
        guard segLen > 0, cycle > 0 else { return }
        node.stop()
        gen += 1
        var at = max(0, e)
        if reps > 0, at / cycle >= AVAudioFramePosition(reps) { at = 0 }
        base = at
        elapsed = at
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback)
            try s.setActive(true)
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            problem = "ما اشتغل الصوت، جرب مرة ثانية"
            halt()
            return
        }
        problem = nil
        let rep = Int(at / cycle)
        queue(rep, from: at % cycle)
        queue(rep + 1, from: 0)
        node.play()
        playing = true
        timer?.invalidate()
        let t = Timer(timeInterval: 0.2, repeats: true) { _ in Task { @MainActor in HifzPlayer.shared.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
        showNow()
    }

    /// إعادة وحدة: البداية، الوسط، النهاية، وبعدها السكتة. لما تخلص نجهز اللي بعد الجاية
    private func queue(_ rep: Int, from pos: AVAudioFramePosition) {
        guard let file, reps == 0 || rep < reps else { return }
        let final = reps > 0 && rep == reps - 1
        let g = gen
        let done: AVAudioPlayerNodeCompletionHandler = { _ in
            Task { @MainActor in HifzPlayer.shared.finished(rep, g, final) }
        }
        let h = AVAudioFramePosition(head?.frameLength ?? 0), t = AVAudioFramePosition(tail?.frameLength ?? 0)
        let hasGap = gapLen > 0 && !final
        if pos < segLen - t {
            var p = pos
            if p == 0, let head {
                node.scheduleBuffer(head)
                p = h
            }
            if segLen - t > p {
                node.scheduleSegment(file, startingFrame: segStart + p, frameCount: AVAudioFrameCount(segLen - t - p), at: nil)
            }
            if let tail { schedule(tail, hasGap ? nil : done, final) }
        } else if pos < segLen, let b = Self.silence(file.processingFormat, AVAudioFrameCount(segLen - pos)) {
            schedule(b, hasGap ? nil : done, final)
        }
        guard hasGap else { return }
        var left = gapLen - max(0, pos - segLen)
        let sec = AVAudioFramePosition(rate)
        let odd = left % sec
        if odd > 0, let b = Self.silence(file.processingFormat, AVAudioFrameCount(odd)) {
            left -= odd
            schedule(b, left == 0 ? done : nil, false)
        }
        while left > 0, let second {
            left -= sec
            schedule(second, left <= 0 ? done : nil, false)
        }
    }

    private func schedule(_ b: AVAudioPCMBuffer, _ done: AVAudioPlayerNodeCompletionHandler?, _ final: Bool) {
        guard let done else { node.scheduleBuffer(b); return }
        node.scheduleBuffer(b, completionCallbackType: final ? .dataPlayedBack : .dataConsumed, completionHandler: done)
    }

    private func finished(_ rep: Int, _ g: Int, _ final: Bool) {
        guard g == gen, playing else { return }
        if final {
            halt()
            elapsed = 0
            tick()
            showNow()
        } else {
            queue(rep + 2, from: 0)
        }
    }

    private func halt() {
        gen += 1
        timer?.invalidate()
        timer = nil
        if file != nil {
            node.stop()
            engine.pause()
        }
        playing = false
    }

    private func tick() {
        if playing, let n = node.lastRenderTime, let p = node.playerTime(forNodeTime: n), p.sampleTime >= 0 {
            elapsed = base + AVAudioFramePosition(Double(p.sampleTime) * rate / p.sampleRate)
        }
        guard cycle > 0, let part else { return }
        let rep = Int(elapsed / cycle), pos = elapsed % cycle
        let sec = Double(min(pos, segLen)) / rate
        if clock.pos != sec { clock.pos = sec }
        if clock.silent != (pos > segLen) { clock.silent = pos > segLen }
        if clock.rep != rep {
            clock.rep = rep
            showNow()
        }
        let a = elapsed == 0 && !playing ? 0 : HifzStore.shared.ayah(at: Double(segStart) / rate + sec, in: part)
        if a != ayah { ayah = a }
    }

    private func interrupted(_ type: UInt?, _ opt: UInt) {
        if type == AVAudioSession.InterruptionType.began.rawValue {
            resumeAfterCall = playing
            pause()
        } else if resumeAfterCall {
            resumeAfterCall = false
            if AVAudioSession.InterruptionOptions(rawValue: opt).contains(.shouldResume) { play() }
        }
    }

    /// شاشة القفل
    private func showNow() {
        guard let part else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "البقرة " + part.range,
            MPMediaItemPropertyArtist: "الإعادة \(clock.rep + 1)" + (reps > 0 ? " من \(reps)" : ""),
            MPMediaItemPropertyPlaybackDuration: length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.pos,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
    }

    /// للتصوير بس
    func fake() {
        part = HifzPart(id: "c", title: "", from: 8, to: 20)
        if let part, let (s, e) = HifzStore.shared.times(part) { segLen = AVAudioFramePosition((e - s) * rate) }
        clock.pos = 48
        clock.rep = 2
        ayah = 10
    }
}
