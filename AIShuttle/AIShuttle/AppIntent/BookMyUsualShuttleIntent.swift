//
//  BookMyUsualShuttleIntent.swift
//  AIShuttle
//

import AppIntents
import Foundation
import OSLog
import WidgetKit

public struct BookMyUsualShuttleIntent: AppIntent {
    public static var title: LocalizedStringResource = "Book My Usual Shuttle"

    // Siri's language model reads this metadata when deciding whether a
    // request belongs to this app, so describe the action plainly.
    public static var description = IntentDescription(
        "Books a seat on your usual Clear Path commuter shuttle from Home to Office for the day the user names, such as tomorrow or Monday. Books tomorrow when no day is given.",
        categoryName: "Shuttle Booking",
        searchKeywords: ["shuttle", "book shuttle", "usual shuttle", "commute", "office shuttle", "Clear Path"]
    )

    // One intent rather than separate "tomorrow" and "for a day" intents:
    // with two near-identical phrase sets, Siri on iOS 27 picked the
    // tomorrow intent even for an exactly typed "...for Friday..." phrase.
    // No default either, so a missing day stays visible as nil; the dialog
    // and card always name the day that was booked.
    @Parameter(
        title: "Day",
        description: "The day the user said: today, tomorrow, or a weekday such as Monday.",
        requestValueDialog: "Which day should I book?"
    )
    public var day: BookingDay?

    public static var parameterSummary: some ParameterSummary {
        Summary("Book my usual shuttle for \(\.$day)")
    }

    private let apiClient: BookingAPIClient

    public init() {
        self.apiClient = .withTimeouts()
    }

    public init(day: BookingDay? = nil, apiClient: BookingAPIClient) {
        self.apiClient = apiClient
        self.day = day
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        // Visible in Console.app (subsystem com.yourcompany.AIShuttle): shows
        // whether Siri filled the day from "…for Thursday…".
        Logger.siri.info("BookMyUsualShuttleIntent day=\(day?.rawValue ?? "nil", privacy: .public)")

        // No day means tomorrow ("Book my usual shuttle with Clear Path").
        // When tomorrow is a weekend, Siri may have dropped a spoken day
        // ("…for Thursday…" said on a Saturday), so ask instead.
        let tomorrow = BookingDay.tomorrow.date()
        if day == nil, Calendar.current.isDateInWeekend(tomorrow) {
            throw $day.needsValueError("Shuttles don't run on \(tomorrow.formatted(.dateTime.weekday(.wide)))s. Which day should I book?")
        }

        let booked = try await ShuttleBooking.book(on: (day ?? .tomorrow).date(), using: apiClient)

        // Siri on iOS 27 sometimes matches the no-day phrase and drops a
        // spoken day ("…for Monday…" arrives as nil). If tomorrow was
        // already booked, nothing changed, so ask for the day instead of
        // replying with tomorrow's existing booking.
        if day == nil, booked.alreadyBooked {
            throw $day.needsValueError("You're already booked for tomorrow. Which day should I book?")
        }

        return .result(dialog: booked.dialog, snippetIntent: booked.snippet)
    }
}

enum ShuttleBooking {
    struct Booked {
        let dialog: IntentDialog
        let snippet: BookingSnippetIntent
        let alreadyBooked: Bool
    }

    /// The intent and day are already known, so send a structured request
    /// and let the backend skip the LLM.
    static func book(on date: Date, using apiClient: BookingAPIClient) async throws -> Booked {
        let response: BookingResponse
        do {
            response = try await apiClient.bookUsualShuttle(userId: 1, on: date)
        } catch {
            throw BookingIntentError(error)
        }

        WidgetCenter.shared.reloadAllTimelines()
        HabitReminderID.withdraw(for: date)

        return Booked(
            dialog: IntentDialog(stringLiteral: response.spokenConfirmation),
            snippet: BookingSnippetIntent(bookingId: response.bookingId),
            alreadyBooked: response.alreadyBooked
        )
    }
}

extension Logger {
    nonisolated static let siri = Logger(subsystem: "com.yourcompany.AIShuttle", category: "Siri")
}
