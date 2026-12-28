import Foundation
import UserNotifications

/// The monthly summary (first days of each month) and the year story (from December 30).
/// A notification says it's ready; opening the app shows it once.
@MainActor
final class Recap: ObservableObject {
    static let shared = Recap()

    enum Kind: Identifiable, Hashable {
        case month(String)   // "YYYY-MM"
        case year(String)    // "YYYY"
        var id: String {
            switch self {
            case .month(let k): return "m" + k
            case .year(let y): return "y" + y
            }
        }
    }

    @Published var showing: Kind?

    private let d = UserDefaults.standard

    /// Asks once for notifications and sets the two repeating reminders.
    func schedule() {
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            guard ok else { return }
            let month = UNMutableNotificationContent()
            month.title = "Your month in music"
            month.body = "Your monthly summary is ready: top songs, artists and how long you listened."
            month.sound = .default
            var mc = DateComponents(); mc.day = 1; mc.hour = 10
            c.add(UNNotificationRequest(identifier: "recap.month", content: month,
                                        trigger: UNCalendarNotificationTrigger(dateMatching: mc, repeats: true)))
            let year = UNMutableNotificationContent()
            year.title = "Your year in music is here"
            year.body = "See how much you listened this year. Some of it might surprise you."
            year.sound = .default
            var yc = DateComponents(); yc.month = 12; yc.day = 30; yc.hour = 10
            c.add(UNNotificationRequest(identifier: "recap.year", content: year,
                                        trigger: UNCalendarNotificationTrigger(dateMatching: yc, repeats: true)))
        }
    }

    /// A summary that came out and wasn't opened yet: Home shows "… is ready, tap to view".
    @Published private(set) var ready: Kind?

    /// Called when the app comes to the front: finds a summary that's due and not opened yet.
    func checkDue() {
        let cal = Calendar.current
        let now = Date()
        let y = cal.component(.year, from: now), m = cal.component(.month, from: now), day = cal.component(.day, from: now)
        let items = Library.shared.statItems()

        // Year story: from December 30 to the end of January, for that year.
        let yearKey: String? = (m == 12 && day >= 30) ? String(y) : (m == 1 ? String(y - 1) : nil)
        if let yk = yearKey, d.string(forKey: "recap.year.seen") != yk, !Summary.make(items, .year(yk)).isEmpty {
            ready = .year(yk)
            return
        }
        // Monthly summary: in the first week of the month, for the month before.
        let lm = StatPeriod.lastMonthKey(now)
        if day <= 7, d.string(forKey: "recap.month.seen") != lm, !Summary.make(items, .month(lm)).isEmpty {
            ready = .month(lm)
            return
        }
        ready = nil
    }

    /// Opens a summary. Opening the one Home offers takes the button away.
    func open(_ k: Kind) {
        switch k {
        case .month(let mk): if mk >= (d.string(forKey: "recap.month.seen") ?? "") { d.set(mk, forKey: "recap.month.seen") }
        case .year(let yk): if yk >= (d.string(forKey: "recap.year.seen") ?? "") { d.set(yk, forKey: "recap.year.seen") }
        }
        if ready == k { ready = nil }
        showing = k
    }

    /// Months and years that have something to show, newest first.
    static func available(_ items: [StatItem]) -> (months: [String], years: [String]) {
        var months = Set<String>()
        for it in items { for (k, v) in it.stat.m where (v.first ?? 0) > 0 || (v.count > 1 && v[1] >= 60) { months.insert(k) } }
        let cur = StatPeriod.monthKey()
        let cal = Calendar.current
        let now = Date()
        let y = cal.component(.year, from: now)
        let storyOpen = cal.component(.month, from: now) == 12 && cal.component(.day, from: now) >= 30
        // A year shows once it's over (or from December 30 for this year).
        let years = Set(months.map { String($0.prefix(4)) }).filter { Int($0).map { $0 < y || (storyOpen && $0 == y) } ?? false }
        return (months.filter { $0 <= cur }.sorted(by: >), years.sorted(by: >))
    }
}
