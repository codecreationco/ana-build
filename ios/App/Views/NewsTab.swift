import SwiftUI
import UIKit

enum NwRoute: Hashable {
    case country(String), event(String), file(String)
}

/// تاب الأخبار: الجديد (اللي ما قريته بس)، الدول، والملفات
struct NewsTab: View {
    @EnvironmentObject var life: LifeStore
    @State private var path: [NwRoute] = []
    @State private var seg = 0
    @State private var query = ""
    @State private var results: [NwEvent]? = nil
    @State private var searchFailed = false

    var body: some View {
        NavigationStack(path: $path) {
            TabPage {
                PageHead(title: "الأخبار", sub: subtitle)
                HStack(spacing: T.s2) {
                    SegText(items: ["الجديد", "الدول", "الملفات"], sel: $seg)
                    if hasChat {
                        SmallButton(text: "حدث", label: "حدث الأخبار: ينسخ الكلمة ويفتح المحادثة") { openChat() }
                            .padding(.top, T.s2)
                    }
                }
                if let s = life.news {
                    switch seg {
                    case 0: fresh(s)
                    case 1: countries(s)
                    default: files(s)
                    }
                } else {
                    EmptyNote(text: life.newsError ? "ما في اتصال" : "يجيب الأخبار…").padding(.top, T.s4)
                }
            }
            .navigationDestination(for: NwRoute.self) { r in
                switch r {
                case .country(let c): NwCountryPage(country: c)
                case .event(let id): NwEventPage(id: id)
                case .file(let id): NwFileView(id: id)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task(id: query) { await search() }
            .onReceive(ScrollTop.shared.$signal) { s in
                if s.tab == 2, s.n > 0, !path.isEmpty { path = [] }
            }
            .onReceive(Snap.shared.$index) { i in
                let st = Snap.steps[min(i, Snap.steps.count - 1)]
                guard Snap.on, st.tab == 2 else { return }
                seg = st.seg
                let want: [NwRoute] = st.name.hasPrefix("newsevent") ? [.event("a")]
                    : st.name.hasPrefix("newsfile-") ? [.file("t1")]
                    : st.name.hasPrefix("newscountry") ? [.country("الدولة أ")] : []
                if path != want { path = want }
            }
        }
    }

    private var subtitle: String {
        guard let s = life.news else { return "" }
        var p: [String] = []
        if let at = s.at { p.append("آخر تحديث " + NwTime.when(at)) }
        if life.newsError { p.append("ما في اتصال") } else if let c = s.channels { p.append("\(c) قناة") }
        return p.joined(separator: " · ")
    }

    // MARK: حدث

    private var hasChat: Bool { !(life.news?.chatUrl ?? "").isEmpty }

    /// ينسخ «حدث» ويفتح المحادثة بتطبيق Claude، وإذا ما انفتح التطبيق يفتح الرابط عادي
    private func openChat() {
        guard let u = URL(string: life.news?.chatUrl ?? "") else { return }
        UIPasteboard.general.string = "حدث"
        life.toast = UndoToast(text: "نسخت «حدث»، الصقها بالمحادثة")
        UIApplication.shared.open(u, options: [.universalLinksOnly: true]) { ok in
            if !ok { UIApplication.shared.open(u) }
        }
    }

    // MARK: الجديد

    @ViewBuilder
    private func fresh(_ s: NwState) -> some View {
        let list = s.freshEvents, shorts = s.freshShorts
        if list.isEmpty && shorts.isEmpty {
            EmptyNote(text: "قريت كل شي، ما في جديد").padding(.top, T.s4)
        } else {
            ForEach(list) { e in
                NwCard(e: e) { life.newsRead(event: e.id, n: s.n ?? e.n ?? 0) }
                    .padding(.top, T.s4)
            }
            if !shorts.isEmpty {
                SecLabel(text: "باختصار", trailing: "\(shorts.count)")
                Card {
                    ForEach(shorts.indices, id: \.self) { i in
                        if i > 0 { RowLine() }
                        NwSourceRow(r: shorts[i], short: true)
                    }
                }
            }
            PillButton(text: "قريت الكل", wide: true) { life.newsRead(event: nil, n: s.n ?? 0) }
                .padding(.top, T.s5)
        }
    }

    // MARK: الدول

    @ViewBuilder
    private func countries(_ s: NwState) -> some View {
        HStack(spacing: T.s2) {
            Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(T.faint)
            TextField("", text: $query, prompt: Text("دور بكل الأخبار").foregroundStyle(T.faint))
                .font(T.f(17)).foregroundStyle(T.ink)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(T.faint)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("امسح البحث")
            }
        }
        .padding(.leading, 16).padding(.trailing, query.isEmpty ? 16 : 2)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 16).fill(T.card))
        .padding(.top, T.s4)
        if !cleanQuery.isEmpty {
            if searchFailed {
                EmptyNote(text: "ما في اتصال").padding(.top, T.s4)
            } else if let results {
                if results.isEmpty {
                    EmptyNote(text: "ما لقيت شي").padding(.top, T.s4)
                } else {
                    NwList(events: results, showPlace: true).padding(.top, T.s4)
                }
            } else {
                EmptyNote(text: "يدور…").padding(.top, T.s4)
            }
        } else {
            let list = Self.group(s.events ?? [])
            if list.isEmpty {
                EmptyNote(text: "ما في أخبار آخر 7 أيام").padding(.top, T.s4)
            } else {
                Card {
                    ForEach(Array(list.enumerated()), id: \.element.name) { i, g in
                        if i > 0 { RowLine() }
                        NavigationLink(value: NwRoute.country(g.name)) {
                            NwLinkLabel(title: g.name, sub: g.sub, unread: g.unread)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, T.s4)
                Foot(text: "آخر 7 أيام. الأقدم يطلع بالبحث")
            }
        }
    }

    private struct Country {
        let name: String
        let count: Int
        let unread: Int
        let topics: [String]
        var sub: String { topics.prefix(3).joined(separator: "، ") }
    }

    private static func group(_ events: [NwEvent]) -> [Country] {
        Dictionary(grouping: events) { $0.c ?? "" }
            .map { k, v in
                var seen: [String] = []
                for e in v { if let t = e.topicName, !seen.contains(t) { seen.append(t) } }
                return Country(name: k, count: v.count, unread: v.filter(\.unread).count, topics: seen)
            }
            .sorted { ($0.unread, $0.count, $1.name) > ($1.unread, $1.count, $0.name) }
    }

    private var cleanQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func search() async {
        results = nil
        searchFailed = false
        let q = cleanQuery
        guard !q.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        let r = await life.newsSearch(q)
        guard !Task.isCancelled else { return }
        results = r
        searchFailed = r == nil
    }

    // MARK: الملفات

    @ViewBuilder
    private func files(_ s: NwState) -> some View {
        let list = s.files ?? []
        if list.isEmpty {
            EmptyNote(text: "ما في ملفات للحين").padding(.top, T.s4)
        } else {
            Card {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { RowLine() }
                    NavigationLink(value: NwRoute.file(f.id)) {
                        NwLinkLabel(title: f.name ?? "", sub: f.story ?? "", unread: f.unread ?? 0, pinned: f.pinned == true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, T.s4)
        }
    }
}

// MARK: - أجزاء مشتركة

/// نقطة «جديد عليك»
private struct FreshDot: View {
    var body: some View {
        Circle().fill(T.accent).frame(width: 7, height: 7).accessibilityLabel("جديد")
    }
}

private struct NwLinkLabel: View {
    let title: String
    let sub: String
    let unread: Int
    var pinned = false

    var body: some View {
        HStack(spacing: T.s3) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(T.f(18)).foregroundStyle(T.ink)
                    if pinned {
                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(T.muted).accessibilityLabel("مثبت")
                    }
                }
                if !sub.isEmpty {
                    Text(sub).font(T.f(14)).foregroundStyle(T.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if unread > 0 {
                Text(verbatim: "\(unread) جديد").font(T.f(13, .bold)).foregroundStyle(T.accent)
            }
            Chevron()
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// «متضارب»، «غير مؤكد»… ما تطلع إذا فاضية
private struct TrustLine: View {
    let text: String?
    var body: some View {
        if let text, !text.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12, weight: .semibold))
                Text(text).font(T.f(14, .bold))
            }
            .foregroundStyle(T.ink.opacity(0.75))
        }
    }
}

private enum NwText {
    static func place(_ e: NwEvent) -> String {
        [e.c, e.topicName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func status(_ s: String?) -> String? {
        switch s {
        case "new": return "جديد"
        case "more": return "تكملة"
        case "fix": return "تصحيح"
        default: return nil
        }
    }

    /// «عنوان: معلومة»
    static func split(_ x: String) -> (String?, String) {
        guard let r = x.range(of: ": "), x.distance(from: x.startIndex, to: r.lowerBound) <= 40 else { return (nil, x) }
        return (String(x[..<r.lowerBound]), String(x[r.upperBound...]))
    }
}

/// كرت الخبر بـ«الجديد». المفصلي له شريط فاتح فوق وعنوان أكبر، عشان يبين إنه مو عادي
private struct NwCard: View {
    let e: NwEvent
    let read: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: NwRoute.event(e.id)) {
                VStack(alignment: .leading, spacing: 0) {
                    if e.big >= 2 {
                        Text("خبر مفصلي").font(T.f(16, .bold)).foregroundStyle(T.pillInk)
                            .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            .background(T.pill)
                    }
                    content.padding(.horizontal, 18).padding(.top, T.s4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("يفتح تفاصيل الخبر والقنوات اللي نقلته")
            HStack {
                NavigationLink(value: NwRoute.event(e.id)) {
                    Text("التفاصيل والقنوات").font(T.f(15)).foregroundStyle(T.muted)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                PillButton(text: "قريته", ghost: e.big < 2, action: read)
            }
            .padding(.horizontal, 18).padding(.top, T.s2).padding(.bottom, T.s3)
        }
        .background(e.big >= 2 ? T.card2 : T.card)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay {
            if e.big >= 2 { RoundedRectangle(cornerRadius: 22).strokeBorder(T.pill, lineWidth: 1.5) }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let s = NwText.status(e.status) { Text(s).font(T.f(14, .bold)).foregroundStyle(T.accent) }
                Text(NwText.place(e)).font(T.f(14)).foregroundStyle(T.muted).lineLimit(1)
                Spacer(minLength: T.s2)
                Text(NwTime.when(e.t)).font(T.f(13)).monospacedDigit().foregroundStyle(T.faint).fixedSize()
            }
            Text(e.title ?? "")
                .font(T.f(e.big >= 2 ? 30 : (e.big == 1 ? 23 : 18), .bold))
                .foregroundStyle(T.ink)
            TrustLine(text: e.trust)
            if e.status == "new" {
                Text(e.sum ?? "").font(T.f(17)).foregroundStyle(T.ink).lineSpacing(4)
            } else {
                if let was = e.was, !was.isEmpty {
                    Text("وين وصلنا").font(T.f(13)).foregroundStyle(T.faint).padding(.top, 4)
                    Text(was).font(T.f(16)).foregroundStyle(T.muted).lineSpacing(3)
                }
                Text("الجديد").font(T.f(13, .bold)).foregroundStyle(T.accent).padding(.top, 4)
                let up = e.news ?? []
                ForEach(up.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 0) {
                        Text((up[i].k == "fix" ? "تصحيح: " : "") + (up[i].x ?? ""))
                            .font(T.f(17)).foregroundStyle(T.ink).lineSpacing(4)
                        Text(NwTime.when(up[i].t)).font(T.f(13)).foregroundStyle(T.faint)
                    }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// أخبار بصفوف (الدول والبحث)
private struct NwList: View {
    let events: [NwEvent]
    var showPlace = false

    var body: some View {
        Card {
            ForEach(Array(events.enumerated()), id: \.element.id) { i, e in
                if i > 0 { RowLine() }
                NavigationLink(value: NwRoute.event(e.id)) { row(e) }.buttonStyle(.plain)
            }
        }
    }

    private func row(_ e: NwEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if e.unread { FreshDot() }
                if e.big >= 2 { BigTag() }
                Text(showPlace ? NwText.place(e) : NwTime.when(e.t)).font(T.f(13)).foregroundStyle(T.faint).lineLimit(1)
                if showPlace {
                    Spacer(minLength: T.s2)
                    Text(NwTime.when(e.t)).font(T.f(13)).foregroundStyle(T.faint).fixedSize()
                }
            }
            Text(e.title ?? "").font(T.f(e.big >= 2 ? 22 : (e.big == 1 ? 19 : 17), e.big > 0 ? .bold : .regular)).foregroundStyle(T.ink)
            if let s = e.sum, !s.isEmpty {
                Text(s).font(T.f(14)).foregroundStyle(T.muted).lineLimit(2)
            }
            TrustLine(text: e.trust)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(e.big >= 2 ? T.card2 : Color.clear)
        .contentShape(Rectangle())
    }
}

private struct BigTag: View {
    var body: some View {
        Text("مفصلي").font(T.f(12, .bold)).foregroundStyle(T.pillInk)
            .padding(.horizontal, 9).padding(.vertical, 1)
            .background(Capsule().fill(T.pill))
    }
}

/// قناة وشنو قالت. الضغطة تفتح المنشور
private struct NwSourceRow: View {
    let r: NwRow
    var short = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let u = URL(string: r.url ?? "") { openURL(u) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if short {
                    Text(r.x ?? "").font(T.f(17)).foregroundStyle(T.ink).lineSpacing(3)
                    Text(verbatim: "\(r.name ?? r.ch ?? "") · \(NwTime.when(r.t))").font(T.f(13)).foregroundStyle(T.faint)
                } else {
                    HStack(spacing: 6) {
                        if r.fresh == true { FreshDot() }
                        Text(r.name ?? r.ch ?? "").font(T.f(15, .bold)).foregroundStyle(T.ink)
                        Spacer(minLength: T.s2)
                        Text(NwTime.when(r.t)).font(T.f(13)).monospacedDigit().foregroundStyle(T.faint).fixedSize()
                    }
                    Text(r.x ?? "").font(T.f(17)).foregroundStyle(T.ink).lineSpacing(3)
                    if let s = r.s, !s.isEmpty {
                        Text("المصدر: " + s).font(T.f(14)).foregroundStyle(T.muted)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("يفتح المنشور")
    }
}

private struct NwSources: View {
    let rows: [NwRow]
    var body: some View {
        Card {
            ForEach(rows.indices, id: \.self) { i in
                if i > 0 { RowLine() }
                NwSourceRow(r: rows[i])
            }
        }
    }
}

// MARK: - صفحة الدولة

private struct NwCountryPage: View {
    @EnvironmentObject var life: LifeStore
    @Environment(\.dismiss) private var dismiss
    let country: String

    var body: some View {
        let list = (life.news?.events ?? []).filter { ($0.c ?? "") == country }
            .sorted { ($0.t ?? "") > ($1.t ?? "") }
        var topics: [String] = []
        for e in list where !topics.contains(e.topic ?? "") { topics.append(e.topic ?? "") }
        return TabPage {
            PageHead(title: country, back: { dismiss() })
            ForEach(topics, id: \.self) { t in
                let ev = list.filter { ($0.topic ?? "") == t }
                NavigationLink(value: NwRoute.file(t)) {
                    HStack(spacing: 6) {
                        Text(ev.first?.topicName ?? "").font(T.f(18, .bold)).foregroundStyle(T.ink)
                        Spacer()
                        Text("القصة كاملة").font(T.f(14)).foregroundStyle(T.muted)
                        Chevron()
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 2).padding(.top, T.s5)
                NwList(events: ev)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: - صفحة الخبر

private struct NwEventPage: View {
    @EnvironmentObject var life: LifeStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var full: NwEvent?
    @State private var failed = false
    @State private var fixing = false

    var body: some View {
        // الكرت من القائمة يطلع على طول، والتفصيل يوصل بعده
        let e = full ?? life.news?.events?.first { $0.id == id }
        TabPage {
            PageHead(title: "الخبر", sub: e.map(NwText.place), back: { dismiss() })
            if let e {
                head(e)
                if full != nil { details(e) }
                else if failed { retry }
                else { EmptyNote(text: "يجيب التفاصيل…").padding(.top, T.s4) }
                if full != nil {
                    if e.unread {
                        PillButton(text: "قريته", wide: true) {
                            life.newsRead(event: id, n: e.n ?? 0)
                            dismiss()
                        }
                        .padding(.top, T.s5)
                    }
                    Button { fixing = true } label: {
                        Text("صحح الموضوع أو الحجم").font(T.f(15)).foregroundStyle(T.muted)
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, T.s3)
                }
            } else if failed {
                retry
            } else {
                EmptyNote(text: "يجيب الخبر…").padding(.top, T.s4)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: life.news?.n) { await load() }
        .sheet(isPresented: $fixing) {
            if let e = full {
                NwFixSheet(e: e, topics: life.news?.topics ?? []) { t, s in
                    Task { await life.newsFix(id, topic: t, size: s); await load() }
                }
                .sheetStyle(400)
            }
        }
    }

    private func load() async {
        if let x = await life.newsEvent(id) { full = x; failed = false } else if !Task.isCancelled { failed = full == nil }
    }

    private var retry: some View {
        VStack(spacing: T.s2) {
            EmptyNote(text: "ما قدرت أجيب التفاصيل")
            SmallButton(text: "جرب مرة ثانية") { failed = false; Task { await load() } }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, T.s4)
    }

    private func head(_ e: NwEvent) -> some View {
        VStack(alignment: .leading, spacing: T.s2) {
            HStack(spacing: T.s2) {
                if e.big >= 2 { BigTag() } else if e.big == 1 { OutlineChip(text: "كبير") }
                Text(NwTime.when(e.t)).font(T.f(14)).monospacedDigit().foregroundStyle(T.muted)
            }
            Text(e.title ?? "").font(T.f(e.big >= 2 ? 32 : 26, .bold)).foregroundStyle(T.ink)
            TrustLine(text: e.trust)
            if let s = e.sum, !s.isEmpty {
                Text(s).font(T.f(18)).foregroundStyle(T.ink).lineSpacing(5)
            }
        }
        .padding(.top, T.s4)
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private func details(_ e: NwEvent) -> some View {
        let det = e.det ?? [], conf = e.conf ?? [], rows = e.rows ?? [], prev = e.prev ?? [], log = e.log ?? []
        if !det.isEmpty {
            SecLabel(text: "التفاصيل")
            Card {
                ForEach(det.indices, id: \.self) { i in
                    if i > 0 { RowLine() }
                    let p = NwText.split(det[i].x ?? "")
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if det[i].fresh == true { FreshDot() }
                            if let h = p.0 { Text(h).font(T.f(14)).foregroundStyle(T.muted) }
                        }
                        Text(p.1).font(T.f(17)).foregroundStyle(T.ink).lineSpacing(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                }
            }
        }
        if !conf.isEmpty {
            SecLabel(text: "نقاط الاختلاف")
            ForEach(conf.indices, id: \.self) { i in
                HStack(spacing: 6) {
                    if conf[i].fresh == true { FreshDot() }
                    Text(conf[i].q ?? "").font(T.f(18, .bold)).foregroundStyle(T.ink)
                }
                .padding(.horizontal, 2)
                .padding(.top, i == 0 ? 0 : T.s5).padding(.bottom, T.s2)
                NwSources(rows: conf[i].rows ?? [])
            }
        }
        if !rows.isEmpty {
            SecLabel(text: "القنوات اللي نقلت وشنو قالت", trailing: "\(rows.count)")
            NwSources(rows: rows)
        }
        if !prev.isEmpty {
            SecLabel(text: "قبلها")
            NwSources(rows: prev)
        }
        if !log.isEmpty {
            SecLabel(text: "تطور الخبر")
            Card {
                ForEach(log.indices, id: \.self) { i in
                    if i > 0 { RowLine() }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: NwTime.when(log[i].t) + (log[i].k == "fix" ? " · تصحيح" : "")).font(T.f(13)).foregroundStyle(T.faint)
                        Text(log[i].x ?? "").font(T.f(17)).foregroundStyle(T.ink).lineSpacing(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                }
            }
        }
    }
}

/// تصحيح: الحجم والموضوع. ينرسل اللي تغير بس
private struct NwFixSheet: View {
    let e: NwEvent
    let topics: [NwTopic]
    let save: (String?, Int?) -> Void
    @State private var size: Int
    @State private var topic: String

    init(e: NwEvent, topics: [NwTopic], save: @escaping (String?, Int?) -> Void) {
        self.e = e
        self.topics = topics
        self.save = save
        _size = State(initialValue: e.size ?? 0)
        _topic = State(initialValue: e.topic ?? "")
    }

    var body: some View {
        EditSheet(title: "صحح الخبر", note: "التحديثات الجاية ما تغير تصحيحك", onSave: {
            save(topic != (e.topic ?? "") ? topic : nil, size != (e.size ?? 0) ? size : nil)
        }) {
            HStack(spacing: T.s2) {
                ForEach(0..<3, id: \.self) { v in
                    Button { size = v } label: {
                        Text(["عادي", "كبير", "مفصلي"][v]).font(T.f(16, .bold))
                            .foregroundStyle(size == v ? T.accent : T.muted)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(RoundedRectangle(cornerRadius: 12).fill(T.card))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(size == v ? T.accent : Color.clear, lineWidth: 1.5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(size == v ? .isSelected : [])
                }
            }
            Menu {
                ForEach(topics) { t in
                    Button { topic = t.id } label: {
                        if t.id == topic { Label(t.name ?? t.id, systemImage: "checkmark") } else { Text(t.name ?? t.id) }
                    }
                }
            } label: {
                HStack {
                    Text("الموضوع").font(T.f(17)).foregroundStyle(T.muted)
                    Spacer()
                    Text(topics.first { $0.id == topic }?.name ?? e.topicName ?? "").font(T.f(17)).foregroundStyle(T.ink)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundStyle(T.muted)
                }
                .padding(.horizontal, 18).frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: 16).fill(T.card))
            }
        }
    }
}

// MARK: - صفحة الملف

private struct NwFileView: View {
    @EnvironmentObject var life: LifeStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var page: NwFilePage?
    @State private var failed = false

    var body: some View {
        let f = life.news?.files?.first { $0.id == id }
        let story = page?.story ?? f?.story ?? ""
        let line = page?.line ?? []
        var days: [String] = []
        for l in line where !days.contains(l.day ?? "") { days.append(l.day ?? "") }
        return TabPage {
            PageHead(title: page?.name ?? f?.name ?? "", sub: page?.c ?? f?.c, back: { dismiss() })
            if let p = page {
                let on = p.pinned == true
                SmallButton(text: on ? "شيل التثبيت" : "ثبته بالملفات") {
                    page?.pinned = !on
                    Task { if await !life.newsPin(id, !on) { page?.pinned = on } }
                }
                .padding(.top, T.s2)
            }
            if !story.isEmpty {
                SecLabel(text: "القصة لين الحين")
                Text(story).font(T.f(18)).foregroundStyle(T.ink).lineSpacing(6).card()
            }
            if page == nil {
                EmptyNote(text: failed ? "ما في اتصال" : "يجيب الأيام…").padding(.top, T.s4)
            }
            ForEach(days, id: \.self) { d in
                SecLabel(text: NwTime.day(d) + " · " + DateKit.dayName(d))
                Card {
                    let rows = line.filter { ($0.day ?? "") == d }
                    ForEach(rows.indices, id: \.self) { i in
                        if i > 0 { RowLine() }
                        NavigationLink(value: NwRoute.event(rows[i].event ?? "")) { row(rows[i]) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: life.news?.n) {
            if let x = await life.newsFile(id) { page = x; failed = false } else { failed = page == nil }
        }
    }

    private func row(_ l: NwLine) -> some View {
        let big = l.size ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if l.fresh == true { FreshDot() }
                if big >= 2 { BigTag() }
                Text(verbatim: NwTime.clock(l.t) + (l.k == "fix" ? " · تصحيح" : "")).font(T.f(13)).foregroundStyle(T.faint)
            }
            Text(l.title ?? "").font(T.f(big >= 2 ? 21 : 17, big > 0 ? .bold : .regular)).foregroundStyle(T.ink)
            if let x = l.x, !x.isEmpty { Text(x).font(T.f(15)).foregroundStyle(T.muted).lineSpacing(3) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(big >= 2 ? T.card2 : Color.clear)
        .contentShape(Rectangle())
    }
}
