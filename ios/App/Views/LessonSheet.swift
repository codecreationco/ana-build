import SwiftUI

/// صفحة الدرس: الموضوع، الملخص، النقاط، الحالة، وملاحظتي
struct LessonSheet: View {
    @EnvironmentObject var life: LifeStore
    @Environment(\.dismiss) private var dismiss
    let courseId: String
    let num: Int
    @State private var open: Set<String> = []

    private func firstLine(_ t: String) -> String {
        t.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-•* ")).replacingOccurrences(of: "**", with: "") }
            .first { !$0.isEmpty } ?? ""
    }

    private func toggle(_ k: String) {
        withAnimation(.easeOut(duration: 0.2)) {
            if open.contains(k) { open.remove(k) } else { open.insert(k) }
        }
    }

    /// قسم يطوى: العنوان يلزق فوق وهو مفتوح، وتحت آخره زر «طوّه»
    @ViewBuilder
    private func fold<C: View>(_ k: String, _ title: String, preview: String, @ViewBuilder _ body: () -> C) -> some View {
        let isOpen = open.contains(k)
        Section {
            if isOpen {
                body()
                Button { toggle(k) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold))
                        Text("طوّه").font(T.f(14))
                    }
                    .foregroundStyle(T.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, T.s2)
            }
        } header: {
            Button { toggle(k) } label: {
                HStack(alignment: .center, spacing: T.s3) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(T.f(18, .semibold)).foregroundStyle(T.ink)
                        if !isOpen {
                            Text(verbatim: preview).font(T.f(14)).foregroundStyle(T.muted).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(T.muted)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(T.bg)
            .overlay(alignment: .bottom) { if !isOpen { Rectangle().fill(T.line).frame(height: 1) } }
            .accessibilityLabel(title + (isOpen ? "، مفتوح" : "، مطوي"))
        }
    }

    var body: some View {
        ZStack {
            T.bg.ignoresSafeArea()
            if let c = life.course(courseId) {
                content(c)
            }
        }
    }

    private func content(_ c: Course) -> some View {
        let inf = life.info(c, num)
        let date = life.dateOf(c, num: num)
        var parts: [String] = []
        if let date { parts.append(DateKit.long(date)) }
        for i in c.stageNames.indices {
            let done = num <= (i == 0 ? c.stageA : c.stageB)
            parts.append(c.stageNames[i] + (done ? " تم" : " باقي"))
        }
        let metaLine = parts.joined(separator: " · ")
        return ScrollView {
            // الأقسام مطوية، وعنوان القسم المفتوح يلزق فوق، فتطويه من أي مكان
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: ([c.title, inf.section].compactMap { $0 } + ["درس \(num)"]).joined(separator: " · ")).font(T.f(14)).foregroundStyle(T.muted)
                        Text(inf.topic ?? "درس \(num)").font(T.f(28, .bold)).foregroundStyle(T.ink)
                        Text(metaLine).font(T.f(14)).foregroundStyle(T.muted)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(T.muted)
                            .frame(width: 40, height: 40).background(Circle().fill(T.card2))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("سكّر")
                }
                .padding(.bottom, T.s3)
                if let prep = inf.prep, !prep.isEmpty {
                    fold("prep", "التحضير", preview: firstLine(prep)) { PrepText(text: prep).card() }
                }
                if let cov = inf.coverage {
                    fold("cov", "من المتن", preview: cov) {
                        Text(cov).font(T.f(17)).lineSpacing(5).foregroundStyle(T.ink).card()
                    }
                }
                if let det = inf.details {
                    fold("det", "شنو فيه", preview: firstLine(det)) {
                        PrepText(text: det).card()
                    }
                }
                fold("sum", "الملخص", preview: inf.summary.map(firstLine) ?? "ما في ملخص للحين") {
                    if let sum = inf.summary {
                        PrepText(text: sum).card()
                    } else {
                        Text("ما في ملخص للحين. ينضاف من المحادثة اللي نرتب فيها الدرس.")
                            .font(T.f(18)).lineSpacing(6).foregroundStyle(T.faint).card()
                    }
                }
                if !inf.points.isEmpty {
                    fold("pts", "النقاط", preview: "\(inf.points.count) نقاط") {
                        Card {
                            ForEach(inf.points.indices, id: \.self) { i in
                                if i > 0 { RowLine() }
                                HStack(alignment: .firstTextBaseline, spacing: T.s3) {
                                    Text(verbatim: "\(i + 1)").font(T.f(14)).monospacedDigit().foregroundStyle(T.muted).frame(width: 20)
                                    Text(inf.points[i]).font(T.f(17)).foregroundStyle(T.ink).lineSpacing(4)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 18).padding(.vertical, 12)
                            }
                        }
                    }
                }
                SecLabel(text: "ملاحظتي")
                NoteField(initial: inf.note ?? "", placeholder: "اكتب أي شي عن هالدرس…") {
                    life.setLessonNote(c.id, num, $0)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, T.s5)
            .padding(.bottom, 40)
        }
    }
}

/// نص التحضير: «## » عنوان، «- » أو «• » نقطة، و«1. » ترقيم، والباقي فقرات
struct PrepText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty {
                    Color.clear.frame(height: 2)
                } else if line.hasPrefix("#") {
                    Text(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                        .font(T.f(19, .bold)).foregroundStyle(T.ink)
                        .padding(.top, 6)
                } else if line.hasPrefix("- ") || line.hasPrefix("• ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").font(T.f(17)).foregroundStyle(T.accent)
                        Text(inline(String(line.dropFirst(2)))).font(T.f(17)).foregroundStyle(T.ink).lineSpacing(5)
                    }
                } else if let r = line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: String(line[r]).trimmingCharacters(in: .whitespaces))
                            .font(T.f(15)).monospacedDigit().foregroundStyle(T.muted)
                        Text(inline(String(line[r.upperBound...]))).font(T.f(17)).foregroundStyle(T.ink).lineSpacing(5)
                    }
                } else {
                    Text(inline(line)).font(T.f(17)).foregroundStyle(T.ink).lineSpacing(6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// نص بدون علامات التنسيق، للمعاينة بسطر أو سطرين
    static func plain(_ t: String) -> String {
        t.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#-•* ")).replacingOccurrences(of: "**", with: "") }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// **عريض** داخل السطر
    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
