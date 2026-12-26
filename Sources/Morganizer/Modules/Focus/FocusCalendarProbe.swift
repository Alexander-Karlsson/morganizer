import EventKit
import Foundation

public protocol FocusCalendarProviding: AnyObject {
    func loadNextEvent(after date: Date, completion: @escaping (FocusCalendarLoadResult) -> Void)
    func requestCalendarAccess(completion: @escaping (Bool) -> Void)
    func startObservingCalendarChanges(_ handler: @escaping () -> Void)
    func stopObservingCalendarChanges()
}

/// Reads the next calendar event via EventKit; never throws to callers.
public final class FocusCalendarProbe: FocusCalendarProviding {
    private let store: EKEventStore
    private var changeObserver: NSObjectProtocol?

    public init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    deinit {
        stopObservingCalendarChanges()
    }

    public func loadNextEvent(after date: Date, completion: @escaping (FocusCalendarLoadResult) -> Void) {
        switch authorizationOutcome() {
        case .granted:
            let event = nextEvent(after: date)
            completion(.loaded(event))
        case .notDetermined:
            completion(.notDetermined)
        case .denied:
            completion(.accessDenied)
        }
    }

    public func requestCalendarAccess(completion: @escaping (Bool) -> Void) {
        if #available(macOS 14.0, *) {
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess, .authorized:
                completion(true)
            case .denied, .restricted, .writeOnly:
                completion(false)
            case .notDetermined:
                store.requestFullAccessToEvents { granted, _ in
                    DispatchQueue.main.async {
                        completion(granted)
                    }
                }
            @unknown default:
                completion(false)
            }
        }
    }

    public func startObservingCalendarChanges(_ handler: @escaping () -> Void) {
        stopObservingCalendarChanges()
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { _ in
            handler()
        }
    }

    public func stopObservingCalendarChanges() {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
        changeObserver = nil
    }

    private enum AuthorizationOutcome {
        case granted
        case notDetermined
        case denied
    }

    private func authorizationOutcome() -> AuthorizationOutcome {
        if #available(macOS 14.0, *) {
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess, .authorized:
                return .granted
            case .notDetermined:
                return .notDetermined
            case .denied, .restricted, .writeOnly:
                return .denied
            @unknown default:
                return .denied
            }
        }
        return .denied
    }

    private func nextEvent(after date: Date) -> NextCalendarEvent? {
        let calendars = store.calendars(for: .event)
        guard !calendars.isEmpty else { return nil }
        let windowEnd = date.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: date, end: windowEnd, calendars: calendars)
        let candidates = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.startDate >= date }
            .sorted { $0.startDate < $1.startDate }
        guard let match = candidates.first else { return nil }
        let title = match.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }
        return NextCalendarEvent(title: title, startDate: match.startDate)
    }
}