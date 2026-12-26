import SwiftUI

// شاشة بداية بدون تصميم: تثبت إن الربط شغال. ChatGPT يبدلها بالتصميم اللي يختاره صاحب التطبيق.
struct HomeScreen: View {
    @EnvironmentObject var store: Store
    @State private var open: Tx?
    @State private var pasting = false

    var body: some View {
        NavigationStack {
            List {
                if Config.demo { Text("بيانات تجريبية: عبّي Config.swift").foregroundStyle(.orange) }
                if store.locked { Text("القاعدة مربوطة بتلفون ثاني. شغّل بـ SQL Editor: delete from owner;").foregroundStyle(.red) }
                if let e = store.error { Text(e).font(.footnote).foregroundStyle(.red) }
                if let s = store.state {
                    Section("الشهر · يوم \(s.day) من \(s.days)") {
                        row("صرفت", s.spent, s)
                        row("من أصل", s.base, s)
                        row("باقي", s.remaining, s)
                    }
                    let needs = s.tx.filter { $0.needs == true }
                    if !needs.isEmpty { Section("تحتاج تصنيف") { ForEach(needs) { tx($0, s) } } }
                    Section("الأقسام") { ForEach(s.categories) { c in row(c.name, c.spent ?? 0, s) } }
                    Section("الحركات") { ForEach(s.tx) { tx($0, s) } }
                }
            }
            .navigationTitle("مصاريفي")
            .toolbar { Button("الصق رسالة") { pasting = true } }
            .refreshable { await store.refresh() }
        }
        .sheet(item: $open) { ClassifySheet(tx: $0).environmentObject(store).environment(\.layoutDirection, .rightToLeft) }
        .sheet(isPresented: $pasting) { PasteSheet().environmentObject(store).environment(\.layoutDirection, .rightToLeft) }
    }

    private func row(_ t: String, _ v: Double, _ s: AppState) -> some View {
        LabeledContent(t) { Text(verbatim: Money.text(v, currency: s.currency)).monospacedDigit() }
    }

    private func tx(_ t: Tx, _ s: AppState) -> some View {
        Button { open = t } label: {
            LabeledContent {
                Text(verbatim: t.amount.map { (t.neutral ? "" : t.isIn ? "+" : "−") + Money.text($0, currency: s.currency) } ?? "؟").monospacedDigit()
            } label: {
                Text(verbatim: store.title(t))
                Text(t.date, format: .dateTime.day().month().hour().minute())
            }
        }
        .foregroundStyle(.primary)
    }
}

struct ClassifySheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let tx: Tx
    @State private var pick = ""
    @State private var inBudget = true
    @State private var learn = true
    @State private var word = ""

    var body: some View {
        NavigationStack {
            Form {
                if let r = tx.raw { Section("رسالة البنك") { Text(verbatim: r).font(.footnote).textSelection(.enabled) } }
                Section("شنو هذي؟") {
                    Picker("التصنيف", selection: $pick) {
                        Text("اختار").tag("")
                        if tx.isIn {
                            ForEach(store.state?.incomes ?? []) { Text($0.name).tag("i\($0.id)") }
                            Text("دخل ثاني").tag("income")
                            Text("استرجاع").tag("refund")
                        } else {
                            ForEach(store.state?.categories ?? []) { Text($0.name).tag("c\($0.id)") }
                            ForEach(store.state?.commitments ?? []) { Text("التزام: " + $0.name).tag("o\($0.id)") }
                            Text("سداد البطاقة").tag("card_payment")
                        }
                        Text("تحويل بين حساباتي").tag("transfer")
                        Text("تجاهلها").tag("ignored")
                    }
                    Toggle("داخل ميزانية الشهر", isOn: $inBudget)
                }
                Section {
                    Toggle("علّم التطبيق", isOn: $learn)
                    if learn { TextField("كلمة من الرسالة", text: $word) }
                } footer: { Text("أي رسالة فيها هالكلمة تتصنف نفس الشي من اليوم وطالع.") }
            }
            .navigationTitle("تصنيف")
            .toolbar { Button("احفظ", action: save).disabled(pick.isEmpty) }
            .onAppear { word = tx.merchant ?? ""; learn = tx.merchant != nil; inBudget = tx.inBudget ?? true }
        }
    }

    private func save() {
        let id = Int(pick.dropFirst()), w = learn && word.count >= 3 ? word : nil
        Task {
            let ok: Bool
            switch pick.first {
            case "c" where id != nil: ok = await store.edit(tx.id, kind: "expense", categoryId: id, inBudget: inBudget, details: tx.details, learn: w)
            case "o" where id != nil: ok = await store.edit(tx.id, kind: "expense", commitmentId: id, details: tx.details, learn: w)
            case "i" where id != nil: ok = await store.edit(tx.id, kind: "income", incomeId: id, inBudget: inBudget, details: tx.details, learn: w)
            default: ok = await store.edit(tx.id, kind: pick, inBudget: inBudget, details: tx.details, learn: w)
            }
            if ok { dismiss() }
        }
    }
}

struct PasteSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("الصق رسالة البنك هني", text: $text, axis: .vertical).lineLimit(4...10)
                if let note { Text(note).foregroundStyle(.orange) }
            }
            .navigationTitle("رسالة بنك")
            .toolbar { Button("سجّل") { Task { note = await store.addMessage(text); if note == nil { dismiss() } } }.disabled(text.isEmpty) }
        }
    }
}
