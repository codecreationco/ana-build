import Foundation

// الأخبار: محادثة «الأخبار» تعبي القاعدة، والتطبيق يقرا ويعلّم «قريته» عن طريق دوال news_* بس.

struct NwUpdate: Codable, Equatable {
    var x: String?
    var t: String?
    /// new / more / fix
    var k: String?
}

struct NwRow: Codable, Equatable {
    var ch: String?
    var name: String?
    var x: String?
    /// المصدر اللي نقلت عنه القناة
    var s: String?
    var t: String?
    var url: String?
    var fresh: Bool?
}

struct NwDetail: Codable, Equatable {
    var x: String?
    var fresh: Bool?
}

struct NwConflict: Codable, Equatable {
    var q: String?
    var fresh: Bool?
    var rows: [NwRow]?
}

struct NwEvent: Codable, Equatable, Identifiable {
    var id: String
    var c: String?
    var topic: String?
    var topicName: String?
    var title: String?
    var size: Int?
    var trust: String?
    var sum: String?
    var t: String?
    /// رقم آخر تحديث لمس الخبر
    var n: Int?
    /// new / more / fix / read
    var status: String?
    var was: String?
    var news: [NwUpdate]?
    // بصفحة الخبر بس
    var det: [NwDetail]?
    var conf: [NwConflict]?
    var rows: [NwRow]?
    var prev: [NwRow]?
    var log: [NwUpdate]?

    var unread: Bool { status != "read" }
    var big: Int { size ?? 0 }
}

struct NwFile: Codable, Equatable, Identifiable {
    var id: String
    var name: String?
    var c: String?
    var story: String?
    var pinned: Bool?
    var events: Int?
    var unread: Int?
    var t: String?
}

struct NwTopic: Codable, Equatable, Identifiable {
    var id: String
    var name: String?
}

struct NwLine: Codable, Equatable {
    var event: String?
    var title: String?
    var size: Int?
    var x: String?
    var t: String?
    var k: String?
    var day: String?
    var fresh: Bool?
}

struct NwFilePage: Codable, Equatable {
    var id: String
    var name: String?
    var c: String?
    var story: String?
    var pinned: Bool?
    var line: [NwLine]?
}

struct NwState: Codable, Equatable {
    /// رقم آخر تحديث: ينرسل مثل ما هو مع «قريت»، عشان اللي يوصل بعد العرض ما ينحسب مقري
    var n: Int?
    var at: String?
    var readN: Int?
    var unread: Int?
    var chatUrl: String?
    var channels: Int?
    var events: [NwEvent]?
    var files: [NwFile]?
    var topics: [NwTopic]?
    var shorts: [NwRow]?

    var freshEvents: [NwEvent] { (events ?? []).filter(\.unread) }
    var freshShorts: [NwRow] { (shorts ?? []).filter { $0.fresh == true } }
}

/// أوقات الأخبار بتوقيت الكويت
enum NwTime {
    static func clock(_ iso: String?) -> String {
        guard let d = RecSession.date(iso) else { return "" }
        let c = DateKit.cal.dateComponents([.hour, .minute], from: d)
        return LFmt.clock((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    static func when(_ iso: String?) -> String {
        guard let d = RecSession.date(iso) else { return "" }
        let k = DateKit.key(d)
        return k == DateKit.todayKey ? clock(iso) : day(k) + " " + clock(iso)
    }

    static func day(_ k: String) -> String {
        let today = DateKit.todayKey
        if k == today { return "اليوم" }
        if k == DateKit.add(-1, to: today) { return "أمس" }
        return "\(DateKit.dayNum(k)) \(DateKit.monthName(k))"
    }
}

extension LifeStore {
    private static var newsCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("news.json")
    }

    static func nwDecode<D: Decodable>(_ type: D.Type, _ o: Any) -> D? {
        guard JSONSerialization.isValidJSONObject(o),
              let data = try? JSONSerialization.data(withJSONObject: o) else { return nil }
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        return try? dec.decode(D.self, from: data)
    }

    func newsRefresh() async {
        guard !Snap.on else { return }
        if news == nil, let data = try? Data(contentsOf: Self.newsCache) {
            news = try? JSONDecoder().decode(NwState.self, from: data)
        }
        do {
            let o = try await LifeSync.rpc("news_get", ["p_key": DeviceKey.get(), "p_days": 7])
            guard let s = Self.nwDecode(NwState.self, o) else { newsError = true; return }
            newsError = false
            if s != news { news = s }
            if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.newsCache, options: .atomic) }
        } catch {
            newsError = true
        }
    }

    func newsEvent(_ id: String) async -> NwEvent? {
        if Snap.on { return NwSample.detail }
        guard let o = try? await LifeSync.rpc("news_event", ["p_key": DeviceKey.get(), "p_id": id]) else { return nil }
        return Self.nwDecode(NwEvent.self, o)
    }

    func newsFile(_ topic: String) async -> NwFilePage? {
        if Snap.on { return NwSample.file }
        guard let o = try? await LifeSync.rpc("news_file", ["p_key": DeviceKey.get(), "p_topic": topic]) else { return nil }
        return Self.nwDecode(NwFilePage.self, o)
    }

    /// nil إذا ما في اتصال
    func newsSearch(_ q: String) async -> [NwEvent]? {
        guard !Snap.on, let o = try? await LifeSync.rpc("news_search", ["p_key": DeviceKey.get(), "p_q": q]) else { return nil }
        return Self.nwDecode([NwEvent].self, o)
    }

    /// «قريته» لخبر، أو «قريت الكل» إذا ما في خبر. n = الرقم اللي كان معروض
    func newsRead(event: String?, n: Int) {
        guard !Snap.on, var s = news else { return }
        let list = (s.events ?? []).map { (e: NwEvent) -> NwEvent in
            guard event == nil || e.id == event else { return e }
            var x = e
            x.status = "read"
            return x
        }
        s.events = list
        s.unread = list.filter(\.unread).count
        if event == nil {
            s.shorts = (s.shorts ?? []).map { r in var x = r; x.fresh = false; return x }
            s.files = (s.files ?? []).map { f in var x = f; x.unread = 0; return x }
        }
        news = s
        Task {
            var body: [String: Any] = ["p_key": DeviceKey.get(), "p_n": n]
            if let event { body["p_event"] = event }
            do { _ = try await LifeSync.rpc("news_read", body) }
            catch { toast = UndoToast(text: "ما انحفظ، جرب مرة ثانية") }
            await newsRefresh()
        }
    }

    func newsFix(_ event: String, topic: String?, size: Int?) async {
        guard !Snap.on, topic != nil || size != nil else { return }
        var body: [String: Any] = ["p_key": DeviceKey.get(), "p_event": event]
        if let topic { body["p_topic"] = topic }
        if let size { body["p_size"] = size }
        do {
            _ = try await LifeSync.rpc("news_fix", body)
            toast = UndoToast(text: "تم التصحيح")
        } catch { toast = UndoToast(text: "ما انحفظ، جرب مرة ثانية") }
        await newsRefresh()
    }

    /// يرجع هل انحفظ
    func newsPin(_ topic: String, _ on: Bool) async -> Bool {
        guard !Snap.on else { return true }
        do { _ = try await LifeSync.rpc("news_pin", ["p_key": DeviceKey.get(), "p_topic": topic, "p_pinned": on]) }
        catch {
            toast = UndoToast(text: "ما انحفظ، جرب مرة ثانية")
            return false
        }
        await newsRefresh()
        return true
    }

    /// سطر الرئيسية
    var newsLine: String {
        guard let s = news else { return "آخر الأخبار" }
        switch s.freshEvents.count {
        case 0: return "ما في جديد"
        case 1: return "خبر جديد"
        case 2: return "خبرين جداد"
        case let n where n <= 10: return "\(n) أخبار جديدة"
        case let n: return "\(n) خبر جديد"
        }
    }
}

/// أخبار وهمية للتصوير بس
enum NwSample {
    private static func ago(_ h: Double) -> String { ISO8601DateFormatter().string(from: Date().addingTimeInterval(-h * 3600)) }

    static var state: NwState {
        NwState(n: 3, at: ago(0.3), readN: 2, unread: 4, chatUrl: "https://claude.ai", channels: 14, events: [
            NwEvent(id: "a", c: "الدولة أ", topic: "t1", topicName: "أ وب", title: "عنوان خبر مفصلي يبين شكله الكبير", size: 2,
                    trust: "متضارب في التفاصيل", sum: "ملخص الخبر بسطرين أو ثلاثة، يقول شنو صار ووين ومتى، وشنو قال كل طرف عنه.", t: ago(1), n: 3, status: "new", news: []),
            NwEvent(id: "b", c: "الدولة أ", topic: "t1", topicName: "أ وب", title: "خبر كبير وصلت له تكملة", size: 1,
                    trust: "", sum: "ملخص", t: ago(2), n: 3, status: "more", was: "المحادثات وقفت أمس بدون اتفاق.",
                    news: [NwUpdate(x: "رجعت المحادثات الظهر، والوسيط يقول في تقدم.", t: ago(2), k: "more"),
                           NwUpdate(x: "عدد الحضور أربعة مو ستة.", t: ago(2), k: "fix")]),
            NwEvent(id: "c", c: "الدولة ج", topic: "t2", topicName: "اقتصاد ج", title: "خبر عادي بسطر واحد", size: 0,
                    trust: "قناة وحدة", sum: "ملخص قصير للخبر العادي.", t: ago(4), n: 3, status: "new", news: []),
            NwEvent(id: "d", c: "الدولة ج", topic: "t2", topicName: "اقتصاد ج", title: "خبر قريته من قبل", size: 0,
                    trust: "", sum: "ملخص قصير.", t: ago(30), n: 2, status: "read", news: []),
        ], files: [
            NwFile(id: "t1", name: "أ وب", c: "الدولة أ", story: "قصة الملف من البداية لين الحين بكلام مرتب.", pinned: true, events: 9, unread: 2, t: ago(1)),
            NwFile(id: "t2", name: "اقتصاد ج", c: "الدولة ج", story: "قصة الملف الثاني.", pinned: false, events: 4, unread: 0, t: ago(30)),
        ], topics: [NwTopic(id: "t1", name: "أ وب"), NwTopic(id: "t2", name: "اقتصاد ج")], shorts: [
            NwRow(name: "قناة أولى", x: "سطر واحد عن تصريح عادي.", t: ago(3), url: "https://t.me", fresh: true),
            NwRow(name: "قناة ثانية", x: "سطر ثاني عن خبر صغير.", t: ago(5), url: "https://t.me", fresh: true),
        ])
    }

    static var detail: NwEvent {
        var e = state.events![0]
        e.det = [NwDetail(x: "المكان: وصف المكان بالتفصيل.", fresh: true), NwDetail(x: "الأرقام: 32 من 40، حسب مسؤول.", fresh: false)]
        e.conf = [NwConflict(q: "هل صار الشي قبل الظهر؟", fresh: true, rows: [
            NwRow(name: "قناة أولى", x: "نعم، قبل الظهر بساعة.", s: "مسؤول", t: ago(1), url: "https://t.me"),
            NwRow(name: "قناة ثانية", x: "لا، بعد الظهر.", s: "بدون مصدر", t: ago(1), url: "https://t.me")])]
        e.rows = [
            NwRow(name: "قناة أولى", x: "نقلت الخبر أول وحدة، وقالت إنه غير مؤكد.", s: "مسؤول", t: ago(1.5), url: "https://t.me", fresh: false),
            NwRow(name: "قناة ثانية", x: "أكدت الخبر ونشرت مقطع.", t: ago(1.2), url: "https://t.me", fresh: true),
        ]
        e.prev = [NwRow(name: "قناة ثالثة", x: "شي صار قبل الخبر بيوم.", t: ago(26), url: "https://t.me")]
        e.log = [NwUpdate(x: "أول خبر عن الموضوع.", t: ago(1.5), k: "new")]
        return e
    }

    static var file: NwFilePage {
        NwFilePage(id: "t1", name: "أ وب", c: "الدولة أ", story: "قصة الملف من البداية لين الحين بكلام مرتب، وشنو موقف كل طرف.", pinned: true, line: [
            NwLine(event: "a", title: "عنوان خبر مفصلي", size: 2, x: "شنو صار بهالتحديث.", t: ago(1), k: "new", day: DateKit.todayKey, fresh: true),
            NwLine(event: "b", title: "خبر كبير", size: 1, x: "تكملة الخبر.", t: ago(2), k: "more", day: DateKit.todayKey, fresh: false),
            NwLine(event: "d", title: "خبر عادي", size: 0, x: "أول خبر بالملف.", t: ago(30), k: "new", day: DateKit.add(-1, to: DateKit.todayKey), fresh: false),
        ])
    }
}
