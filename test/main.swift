import Foundation
var bad = 0
func check(_ n: String, _ c: Bool) { print((c ? "PASS " : "FAIL ") + n); if !c { bad += 1 } }
let demo = try AppState.decode(Data(Demo.json.utf8)); check("demo decodes", demo.tx.count > 5 && demo.categories.count == 5)
await Task { @MainActor in
    let s = Store()
    await s.refresh(); check("claim + state", s.state != nil && !s.locked && s.error == nil); print(s.error ?? "")
    check("cat", await s.save("categories", ["name": "أكل", "color": "#E39B3F", "monthly_limit": nil as Double?, "sort": 0]))
    check("income", await s.save("incomes", ["name": "المعاش", "expected": 900.0, "match": "راتب", "starts_month": true]))
    check("commit", await s.save("commitments", ["name": "القرض", "amount": 200.0, "day": 2, "match": "سداد القرض"]))
    MessageQueue.add("تم إيداع راتب شهر ديسمبر بمبلغ 910.000 د.ك في حسابك 1111 . رصيدك 950.000")
    MessageQueue.add("خصم KWD 2.600 COFFEE SHOP من حسابك 1111 .رصيدك 947.400 KWD")
    MessageQueue.add("رمز التحقق 482913")
    await s.refresh(); check("queue flushed", MessageQueue.count == 0 && s.state?.tx.count == 2)
    guard let t = s.state?.tx.first(where: { $0.merchant == "COFFEE SHOP" }) else { check("tx found", false); return }
    check("needs", t.needs == true && abs(t.date.timeIntervalSinceNow) < 60)
    check("edit+learn", await s.edit(t.id, kind: "expense", categoryId: s.state!.categories[0].id, details: "قهوة", learn: "COFFEE SHOP"))
    check("rule", s.state!.rules.count == 1)
    let pasted = await s.addMessage("خصم KWD 1.400 COFFEE SHOP من حسابك 1111 .رصيدك 946.000 KWD")
    check("paste", pasted == nil && s.state!.tx[0].categoryId != nil)
    let otp = await s.addMessage("OTP 1234 for KWD 5"); check("ignored msg", otp != nil)
    check("manual", await s.addManual(out: true, amount: 5, categoryId: nil, details: "كاش"))
    check("sums", abs(s.state!.spent - 9) < 0.001 && abs(s.state!.base - 710) < 0.001)
    check("delete", await s.deleteTx(s.state!.tx.first { $0.source == "manual" }!.id))
    let off = await s.remove("rules", s.state!.rules[0].id); check("rule off", off && s.state!.rules.isEmpty)
    check("money", Money.text(2.6) == "2.600" && Money.text(1200) == "1,200" && Money.parse("٢٫٥") == 2.5)
}.value
exit(bad == 0 ? 0 : 1)
