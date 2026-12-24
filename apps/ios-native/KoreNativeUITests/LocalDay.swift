import Foundation

extension Date {
    /// The day it is here, `YYYY-MM-DD`, as the app names daily notes and
    /// writes dates. The plain `.iso8601` format gives Greenwich's day.
    var localDay: String { day(in: .current) }

    func day(in zone: TimeZone) -> String {
        ISO8601FormatStyle(dateSeparator: .dash, timeZone: zone).year().month().day().format(self)
    }
}
