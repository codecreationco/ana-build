import SwiftUI

/// الحفظ: صفحات المصحف ورا بعض، ما يبين فيها إلا المقطع المختار، وتحتها مشغل الصوت
struct HifzView: View {
    @ObservedObject private var store = HifzStore.shared
    @ObservedObject private var player = HifzPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    /// الأسطر اللي كشفها وهو مخفي الآيات
    @State private var shown: Set<String> = []

    var body: some View {
        ZStack {
            T.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                GeometryReader { g in
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: T.s3) {
                                ForEach(store.pages(of: store.part)) { p in
                                    PageView(page: p, part: store.part, width: g.size.width - 48, hidden: store.hidden,
                                             shown: $shown, now: player.ayah).id(p.id)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, T.s4)
                        }
                        .scrollIndicators(.hidden)
                        .onChange(of: store.part) { _, p in
                            shown = []
                            if let f = store.pages(of: p).first { proxy.scrollTo(f.id, anchor: .top) }
                        }
                    }
                }
                HifzControls()
            }
        }
        .task {
            guard !Snap.on else { return }
            player.load(store.part)
            await store.refresh()
        }
        .onChange(of: store.hidden) { shown = [] }
        .sheet(isPresented: $picking) {
            HifzPicker()
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
                .presentationDragIndicator(.visible)
                .presentationBackground(T.bg)
        }
        .onAppear {
            guard Snap.on else { return }
            player.fake()
        }
        .onReceive(Snap.shared.$index) { i in
            guard Snap.on else { return }
            let n = Snap.steps[min(i, Snap.steps.count - 1)].name
            guard n.hasPrefix("hifz") else { return }
            store.select(HifzPart(id: "c", title: "مخصص", from: 8, to: 20), .custom)
            store.hidden = n.hasPrefix("hifzhide")
            picking = n.hasPrefix("hifzpick")
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text("الحفظ").font(T.f(32, .bold)).foregroundStyle(T.ink)
                Button { picking = true } label: {
                    HStack(spacing: 6) {
                        Text("البقرة " + store.part.range).font(T.f(17)).foregroundStyle(T.ink)
                        if store.kind != .custom {
                            Text(store.part.title).font(T.f(15)).foregroundStyle(T.muted).lineLimit(1)
                        }
                        Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(T.accent)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("المقطع: البقرة " + store.part.range)
                .accessibilityHint("يغير المقطع")
            }
            Spacer(minLength: T.s2)
            CloseCircle { dismiss() }
        }
        .padding(.horizontal, 20)
        .padding(.top, T.s2)
    }
}

private struct CloseCircle: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(T.muted)
                .frame(width: 44, height: 44).background(Circle().fill(T.card2)).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("سكّر")
    }
}

// MARK: - صفحة المصحف

private struct PageView: View {
    let page: MushafPage
    let part: HifzPart
    let width: CGFloat
    let hidden: Bool
    @Binding var shown: Set<String>
    /// الآية اللي تنقرا الحين
    let now: Int

    var body: some View {
        VStack(spacing: 0) {
            ForEach(page.lines) { l in
                line(l).frame(maxWidth: .infinity).frame(height: width * 0.124)
            }
            Text(verbatim: "\(page.id)").font(T.f(14)).foregroundStyle(T.faint).padding(.top, 4)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 16).fill(T.card))
    }

    private func on(_ a: Int) -> Bool { a >= part.from && a <= part.to }

    @ViewBuilder
    private func line(_ l: MushafLine) -> some View {
        switch l.kind {
        case .surah:
            if part.from == 1 { Text("سورة البقرة").font(T.f(20, .bold)).foregroundStyle(T.ink) } else { Color.clear }
        case .basmala:
            if part.from == 1 {
                Text(verbatim: "\u{FC41}\u{FC42}\u{FC43}\u{FC44}")
                    .font(HifzStore.shared.font(page: 1, size: width / page.k)).foregroundStyle(T.ink).fixedSize()
            } else { Color.clear }
        case .text:
            let mine = l.runs.contains { on($0.ayah) }
            let covered = hidden && mine && !shown.contains(l.id)
            text(l, covered)
                .font(HifzStore.shared.font(page: page.id, size: width / (page.k * 1.004)))
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if covered { Capsule().fill(T.card3).frame(height: 2).padding(.horizontal, 6).padding(.bottom, 9) }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard hidden, mine else { return }
                    if shown.contains(l.id) { shown.remove(l.id) } else { shown.insert(l.id) }
                }
                .accessibilityHidden(!mine || covered)
        }
    }

    /// اللي برا المقطع يبقى مكانه فاضي، عشان كل كلمة تبقى بمكانها بالمصحف
    private func text(_ l: MushafLine, _ covered: Bool) -> Text {
        l.runs.reduce(Text(verbatim: "")) { t, r in
            let vis = on(r.ayah) && !covered
            let ink = !vis ? Color.clear : (now == 0 || now == r.ayah ? T.ink : T.ink.opacity(0.6))
            var x = t + Text(verbatim: r.text).foregroundColor(ink)
            if let m = r.mark { x = x + Text(verbatim: m).foregroundColor(!vis ? .clear : (now == r.ayah ? T.accent : T.muted)) }
            return x
        }
    }
}

// MARK: - المشغل

private struct HifzControls: View {
    @ObservedObject private var store = HifzStore.shared
    @ObservedObject private var player = HifzPlayer.shared
    @ObservedObject private var clock = HifzPlayer.shared.clock
    @State private var drag: Double?

    var body: some View {
        VStack(spacing: T.s2) {
            if let p = player.problem {
                Text(p).font(T.f(15)).foregroundStyle(T.muted)
            }
            bar
            HStack {
                Text(time(drag.map { $0 * player.length } ?? clock.pos))
                Spacer()
                Text(clock.silent ? "سكتة" : "الإعادة \(clock.rep + 1)" + (player.reps > 0 ? " من \(player.reps)" : ""))
                Spacer()
                Text(time(player.length))
            }
            .font(T.f(14)).monospacedDigit().foregroundStyle(T.muted)
            HStack(spacing: T.s4) {
                round(store.hidden ? "eye.slash" : "eye", store.hidden ? "بين الآيات" : "اخف الآيات", tint: store.hidden ? T.accent : T.ink) {
                    store.hidden.toggle()
                }
                round("forward.end.fill", "أول المقطع، أو اللي قبله") { player.step(-1) }
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 24)).foregroundStyle(T.pillInk)
                        .frame(width: 62, height: 62).background(Circle().fill(T.pill)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.playing ? "وقف" : "شغل")
                round("backward.end.fill", "المقطع اللي بعده") { player.step(1) }
                    .opacity(store.neighbor(1) == nil ? 0.35 : 1)
                    .disabled(store.neighbor(1) == nil)
                repeatMenu
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, T.s3)
        .padding(.bottom, T.s2)
        .background(Color(hex: "#0B0B0D").ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { RowLine() }
    }

    private var bar: some View {
        GeometryReader { g in
            let x: Double = drag ?? (player.length > 0 ? clock.pos / player.length : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(T.card3).frame(height: 5)
                Capsule().fill(T.accent).frame(width: max(5, g.size.width * CGFloat(min(max(x, 0), 1))), height: 5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                // الاتجاه من اليمين لليسار
                .onChanged { v in
                    let done: Double = 1.0 - Double(v.location.x) / Double(max(g.size.width, 1))
                    drag = min(max(done, 0), 1)
                }
                .onEnded { _ in
                    if let d = drag { player.seek(d) }
                    drag = nil
                })
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel("مكان التشغيل")
        .accessibilityValue(time(clock.pos))
    }

    private var repeatMenu: some View {
        Menu {
            Picker("كم مرة", selection: Binding(get: { player.reps }, set: { player.setReps($0) })) {
                Text("بدون نهاية").tag(0)
                ForEach([3, 5, 10, 20], id: \.self) { Text(verbatim: $0 == 20 ? "20 مرة" : "\($0) مرات").tag($0) }
            }
            .pickerStyle(.menu)
            Picker("سكتة بين الإعادات", selection: Binding(get: { player.gap }, set: { player.setGap($0) })) {
                Text("بدون").tag(0)
                Text("3 ثواني").tag(3)
                Text("5 ثواني").tag(5)
                Text("10 ثواني").tag(10)
                Text("بقد المقطع").tag(-1)
            }
            .pickerStyle(.menu)
        } label: {
            Group {
                if player.reps == 0 { Image(systemName: "infinity").font(.system(size: 18, weight: .semibold)) }
                else { Text(verbatim: "×\(player.reps)").font(T.f(17, .bold)) }
            }
            .foregroundStyle(T.ink)
            .frame(width: 48, height: 48).background(Circle().fill(T.card2)).contentShape(Circle())
        }
        .accessibilityLabel("الإعادات والسكتة")
    }

    private func round(_ icon: String, _ label: String, tint: Color = T.ink, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(tint)
                .frame(width: 48, height: 48).background(Circle().fill(T.card2)).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func time(_ s: Double) -> String {
        let t = Int(s)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

// MARK: - اختيار المقطع

private struct HifzPicker: View {
    @ObservedObject private var store = HifzStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var seg = HifzStore.shared.kind.rawValue
    @State private var from = HifzStore.shared.part.from
    @State private var to = HifzStore.shared.part.to

    var body: some View {
        let kind = HifzKind(rawValue: seg) ?? .quarters
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("المقطع").font(T.f(28, .bold)).foregroundStyle(T.ink)
                Spacer()
                CloseCircle { dismiss() }
            }
            SegText(items: HifzKind.allCases.map(\.title), sel: $seg)
            if kind == .custom { custom } else { list(kind) }
        }
        .padding(.horizontal, 20)
        .padding(.top, T.s5)
        .onReceive(Snap.shared.$index) { i in
            guard Snap.on else { return }
            seg = Snap.steps[min(i, Snap.steps.count - 1)].seg
        }
    }

    private func list(_ kind: HifzKind) -> some View {
        let parts = store.parts(kind)
        return ScrollView {
            if parts.isEmpty {
                EmptyNote(text: "تقسيماتك تطلع هني لما ترسلها بالمحادثة").padding(.top, T.s4)
            } else {
                Card {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { RowLine() }
                        row(p, kind)
                    }
                }
                .padding(.top, T.s4)
                Foot(text: "الأوقات جاهزة لين الآية \(store.last)").padding(.bottom, T.s5)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func row(_ p: HifzPart, _ kind: HifzKind) -> some View {
        let sel = store.kind == kind && store.part.id == p.id
        return Button { choose(p, kind) } label: {
            HStack(spacing: T.s3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.title).font(T.f(18)).foregroundStyle(sel ? T.accent : T.ink)
                    Text(p.range).font(T.f(14)).foregroundStyle(T.muted)
                }
                Spacer(minLength: T.s2)
                if let (t, page) = store.opening(p.from, words: 4) {
                    Text(verbatim: t).font(store.font(page: page, size: 21)).foregroundStyle(T.muted).lineLimit(1).fixedSize()
                }
                if sel { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(T.accent) }
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(p.title)، \(p.range)")
        .accessibilityAddTraits(sel ? .isSelected : [])
    }

    private var custom: some View {
        VStack(spacing: T.s3) {
            HStack(spacing: T.s3) {
                wheel("من آية", $from, 1...max(store.last, 1))
                wheel("لين آية", $to, from...max(store.last, from))
            }
            PillButton(text: from == to ? "اختار الآية \(from)" : "اختار \(from) لين \(to)", wide: true) {
                choose(HifzStore.custom(from, to), .custom)
            }
            Foot(text: "الأوقات جاهزة لين الآية \(store.last)")
            Spacer(minLength: 0)
        }
        .padding(.top, T.s4)
        .onChange(of: from) { _, f in if to < f { to = f } }
    }

    private func wheel(_ title: String, _ v: Binding<Int>, _ r: ClosedRange<Int>) -> some View {
        VStack(spacing: 0) {
            Text(title).font(T.f(15)).foregroundStyle(T.muted).padding(.top, T.s3)
            Picker(title, selection: v) {
                ForEach(Array(r), id: \.self) { Text(verbatim: "\($0)").font(T.f(22)).tag($0) }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 22).fill(T.card))
    }

    private func choose(_ p: HifzPart, _ k: HifzKind) {
        store.select(p, k)
        HifzPlayer.shared.load(p)
        dismiss()
    }
}
