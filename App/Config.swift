import Foundation

/// الشي الوحيد اللي يتعبى باليد: من Supabase (Project URL و Publishable key).
/// طول ما هم فاضيين، التطبيق يشتغل ببيانات تجريبية عشان تشوف التصميم.
enum Config {
    static let url = ""   // https://xxxxxxxx.supabase.co
    static let key = ""   // sb_publishable_...
    static var demo: Bool { url.isEmpty || key.isEmpty }
}
