import AppIntents
import Foundation
import Security
import SwiftUI

// MARK: - مفتاح التلفون

/// سر عشوائي يتولد مرة على التلفون ويبقى بالـ Keychain. بدونه ماكو أحد يقرا البيانات.
enum DeviceKey {
    private static let account = "masareef.device-key"

    static func get() -> String {
        if let k = read() { return k }
        var b = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        let k = b.map { String(format: "%02x", $0) }.joined()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        var a = q
        a[kSecValueData as String] = Data(k.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock   // عشان الأتمتة تشتغل والتلفون مقفول
        SecItemAdd(a as CFDictionary, nil)
        return k
    }

    /// يقراه إذا موجود، وما يسوي واحد جديد (للأوامر اللي بالخلفية)
    static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var o: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &o) == errSecSuccess, let d = o as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

// MARK: - قاعدة البيانات

enum APIError: LocalizedError {
    case http(Int, String), bad
    var errorDescription: String? {
        switch self {
        case .http(let c, let m): return "خطأ \(c): \(m)"
        case .bad: return "الرد غير مفهوم، أو الرابط بـ Config.swift غلط"
        }
    }
}

enum API {
    /// ينادي دالة SQL. القيم اللي nil تنرسل null
    static func call(_ fn: String, _ args: [String: Any?] = [:], key: String? = nil) async throws -> Data {
        guard let u = URL(string: Config.url.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/rest/v1/rpc/" + fn) else { throw APIError.bad }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.setValue(Config.key, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["p_key": key ?? DeviceKey.get()]
        for (k, v) in args { body[k] = v ?? NSNull() }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw APIError.http(code, String(data: d, encoding: .utf8) ?? "") }
        return d
    }
}

// MARK: - البيانات (نفس اللي ترجعه get_state)

struct Category: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String
    var color: String?
    var icon: String?
    var monthlyLimit: Double?
    var sort: Int?
    var active: Bool?
    var spent: Double?
}

struct Income: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String
    var expected: Double?
    var match: String?
    var amountMin: Double?
    var amountMax: Double?
    var inBudget: Bool?
    var startsMonth: Bool?
    var sort: Int?
    var received: Bool?
    var receivedAmount: Double?
    var receivedAt: String?
}

struct Commitment: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String
    var amount: Double?
    var day: Int?
    var freq: String?
    var dueMonth: Int?
    var match: String?
    var sort: Int?
    var paid: Bool?
    var paidAmount: Double?
    var paidAt: String?
    var dueNow: Bool?
}

struct Tx: Decodable, Identifiable, Hashable {
    var id: Int
    var at: String
    var dir: String                 // in / out
    var kind: String                // expense income transfer card_payment refund unknown
    var amount: Double?
    var approx: Bool?
    var currencyOriginal: String?
    var amountOriginal: Double?
    var account: String?
    var merchant: String?
    var categoryId: Int?
    var commitmentId: Int?
    var incomeId: Int?
    var inBudget: Bool?
    var details: String?
    var balance: Double?
    var raw: String?
    var source: String?
    var needs: Bool?                // يحتاج تصنيف
    var inMonth: Bool?              // داخل الشهر المالي الحالي

    var date: Date { ServerDate.parse(at) ?? .now }
    var isIn: Bool { dir == "in" }
    /// تحويل بين حساباته أو سداد البطاقة: ما ينحسب
    var neutral: Bool { kind == "transfer" || kind == "card_payment" }
}

struct Rule: Decodable, Identifiable, Hashable {
    var id: Int
    var pattern: String
    var categoryId: Int?
    var commitmentId: Int?
    var incomeId: Int?
    var kind: String?
    var inBudget: Bool?
}

struct Account: Decodable, Hashable {
    var last4: String
    var name: String
    var type: String?
}

struct AppState: Decodable {
    var currency: String
    var monthStart: String
    var monthEnd: String
    var day: Int                    // اليوم كم من الشهر المالي
    var days: Int
    var incomeTotal: Double
    var commitmentsTotal: Double
    var base: Double                // المصروف المتاح للشهر
    var estimated: Bool             // فيه مبالغ متوقعة للحين ما نزلت أو ما انخصمت
    var spent: Double
    var remaining: Double
    var extra: Double               // خارج الميزانية
    var uncategorized: Double
    var incomes: [Income]
    var commitments: [Commitment]
    var categories: [Category]
    var tx: [Tx]
    var rules: [Rule]
    var accounts: [Account]
    var settings: [String: String?]

    static func decode(_ d: Data) throws -> AppState {
        let j = JSONDecoder()
        j.keyDecodingStrategy = .convertFromSnakeCase
        return try j.decode(AppState.self, from: d)
    }
}

enum ServerDate {
    /// Postgres يرجع أجزاء الثانية بأطوال مختلفة، فنشيلها
    static func parse(_ s: String) -> Date? {
        let clean = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: clean)
    }
}

enum Money {
    /// 2.6 ← «2.600»، و 12 ← «12». الدينار ٣ خانات، وغيره خانتين
    static func text(_ v: Double, currency: String = "KWD") -> String {
        let digits = ["KWD", "BHD", "OMR", "JOD"].contains(currency) ? 3 : 2
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.maximumFractionDigits = digits
        f.minimumFractionDigits = abs(v - v.rounded()) < 0.0005 ? 0 : digits
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    static func parse(_ s: String) -> Double? {
        let map: [Character: Character] = ["٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4", "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9", "٫": "."]
        return Double(String(s.compactMap { $0 == "," || $0 == "٬" || $0 == " " ? nil : (map[$0] ?? $0) }))
    }
}

// MARK: - رسائل البنك

/// الرسالة تنحفظ بالتلفون أول، وبعدين تنرسل. إذا ماكو نت تنتظر وما تضيع.
enum MessageQueue {
    private static let store = "queue.messages"
    private static let lock = NSLock()
    static let changed = Notification.Name("masareef.changed")

    struct Item: Codable, Equatable { var text: String; var at: Date }

    private static func locked<T>(_ f: (inout [Item]) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        var l = (UserDefaults.standard.data(forKey: store)).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
        let old = l, r = f(&l)
        if l != old { UserDefaults.standard.set(try? JSONEncoder().encode(l), forKey: store) }
        return r
    }

    static var count: Int { locked { $0.count } }
    static func add(_ text: String) { locked { $0.append(Item(text: text, at: .now)) } }

    static func flush() async {
        guard !Config.demo, let key = DeviceKey.read() else { return }
        let iso = ISO8601DateFormatter()
        var sent = false
        for it in locked({ $0 }) {
            do {
                _ = try await API.call("add_message", ["p_text": it.text, "p_at": iso.string(from: it.at)], key: key)
            } catch APIError.http(400, _) {
                // الرسالة نفسها فيها مشكلة: ما نعيدها للأبد
            } catch { break }          // ماكو نت، أو التلفون مو مربوط: تنتظر
            locked { l in if let i = l.firstIndex(of: it) { l.remove(at: i) } }
            sent = true
        }
        if sent { await MainActor.run { NotificationCenter.default.post(name: changed, object: nil) } }
    }
}

/// يطلع بتطبيق الاختصارات باسم «سجّل رسالة بنك»
struct LogBankMessage: AppIntent {
    static var title: LocalizedStringResource = "سجّل رسالة بنك"
    static var description = IntentDescription("يقرا رسالة البنك ويسجلها بالمصاريف")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "نص الرسالة") var text: String
    static var parameterSummary: some ParameterSummary { Summary("سجّل \(\.$text)") }

    func perform() async throws -> some IntentResult {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { MessageQueue.add(t); await MessageQueue.flush() }
        return .result()
    }
}

/// بديل للي يدفع بـ Apple Pay وما توصله رسائل: أتمتة Wallet تعطي المحل والمبلغ
struct LogPayment: AppIntent {
    static var title: LocalizedStringResource = "سجّل دفعة"
    static var description = IntentDescription("يسجل دفعة Apple Pay: المحل والمبلغ")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "المحل") var merchant: String
    @Parameter(title: "المبلغ") var amount: String
    static var parameterSummary: some ParameterSummary { Summary("سجّل \(\.$amount) عند \(\.$merchant)") }

    func perform() async throws -> some IntentResult {
        let a = amount.rangeOfCharacter(from: .letters) == nil && !amount.contains("$") ? "KWD " + amount : amount
        MessageQueue.add("Purchase \(a) at \(merchant)")
        await MessageQueue.flush()
        return .result()
    }
}

// MARK: - حالة التطبيق

@MainActor
final class Store: ObservableObject {
    @Published var state: AppState?
    @Published var error: String?
    /// القاعدة محجوزة لتلفون ثاني (أو المفتاح تغير): الحل بـ SQL: delete from owner;
    @Published var locked = false
    @Published var waiting = 0

    private static let cache = "cache.state"

    init() {
        if Config.demo { state = try? AppState.decode(Data(Demo.json.utf8)) }
        else if let d = UserDefaults.standard.data(forKey: Self.cache) { state = try? AppState.decode(d) }
    }

    func refresh() async {
        guard !Config.demo else { return }
        do {
            if DeviceKey.read() == nil || !UserDefaults.standard.bool(forKey: "claimed") {
                let ok = String(data: try await API.call("claim"), encoding: .utf8)?.contains("true") ?? false
                locked = !ok
                UserDefaults.standard.set(ok, forKey: "claimed")
                if !ok { return }
            }
            await MessageQueue.flush()
            waiting = MessageQueue.count
            try take(await API.call("get_state"))
        } catch { fail(error) }
    }

    private func take(_ d: Data) throws {
        state = try AppState.decode(d)
        UserDefaults.standard.set(d, forKey: Self.cache)
        error = nil
        locked = false
    }

    private func fail(_ e: Error) {
        if case APIError.http(let c, let m) = e, c == 401 || c == 403, m.contains("not allowed") {
            locked = true
            UserDefaults.standard.set(false, forKey: "claimed")
        }
        error = e.localizedDescription
        waiting = MessageQueue.count
    }

    /// كل التعديلات ترجع الحالة الجديدة كاملة
    private func send(_ fn: String, _ args: [String: Any?]) async -> Bool {
        guard !Config.demo else { return true }
        do { try take(await API.call(fn, args)); return true } catch { fail(error); return false }
    }

    /// رسالة ملصوقة باليد. يرجع سبب التجاهل إذا ما انسجلت
    func addMessage(_ text: String) async -> String? {
        guard !Config.demo else { return nil }
        do {
            let o = try JSONSerialization.jsonObject(with: await API.call("add_message", ["p_text": text])) as? [String: Any]
            await refresh()
            if o?["ignored"] as? Bool == true { return "ما انسجلت: " + (o?["why"] as? String ?? "") }
            if o?["dup"] as? Bool == true { return "مسجلة من قبل" }
            return nil
        } catch { fail(error); return error.localizedDescription }
    }

    func addManual(out: Bool, amount: Double, categoryId: Int?, details: String) async -> Bool {
        await send("add_manual", ["p_dir": out ? "out" : "in", "p_amount": amount, "p_category_id": categoryId, "p_details": details])
    }

    /// learn: كلمة من الرسالة. كل رسالة فيها هالكلمة تتصنف نفس الشي من اليوم وطالع
    func edit(_ id: Int, kind: String, categoryId: Int? = nil, commitmentId: Int? = nil, incomeId: Int? = nil,
              inBudget: Bool = true, amount: Double? = nil, details: String? = nil, learn: String? = nil) async -> Bool {
        await send("edit_tx", ["p_id": id, "p_kind": kind, "p_category_id": categoryId, "p_commitment_id": commitmentId, "p_income_id": incomeId,
                               "p_in_budget": inBudget, "p_amount": amount, "p_details": details, "p_learn": learn])
    }

    func deleteTx(_ id: Int) async -> Bool { await send("delete_tx", ["p_id": id]) }

    /// table: categories / commitments / incomes / accounts / settings. المفاتيح بأسماء أعمدة SQL (snake_case)
    func save(_ table: String, _ data: [String: Any?]) async -> Bool {
        await send("save_item", ["p_table": table, "p_data": data.mapValues { $0 ?? NSNull() }])
    }

    /// table: categories / commitments / incomes / rules
    func remove(_ table: String, _ id: Int) async -> Bool { await send("delete_item", ["p_table": table, "p_id": id]) }

    func category(_ id: Int?) -> Category? { id.flatMap { i in state?.categories.first { $0.id == i } } }

    func title(_ t: Tx) -> String {
        if let c = state?.commitments.first(where: { $0.id == t.commitmentId }) { return c.name }
        if let i = state?.incomes.first(where: { $0.id == t.incomeId }) { return i.name }
        switch t.kind {
        case "transfer": return "تحويل بين حساباتي"
        case "card_payment": return "سداد البطاقة"
        default: return t.merchant ?? t.details ?? (t.isIn ? "إيداع" : "خصم")
        }
    }
}
