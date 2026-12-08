import SwiftData
import SwiftUI
import TreadmillCore

/// The History tab: walks grouped by day, newest first. Clicking a walk opens its details.
///
/// The walk in progress is listed too, marked as in progress. The recorder updates that walk in the same
/// context this view reads, so its card keeps up with the treadmill while the window is open, and when the
/// walk ends the same entry simply becomes a finished one.
struct HistoryView: View {
    /// Every saved walk, newest first, including the one in progress.
    static let walksQuery = FetchDescriptor<Walk>(sortBy: [SortDescriptor(\Walk.startedAt, order: .reverse)])

    let units: UnitSystem
    let zones: HeartRateZones

    @Query(HistoryView.walksQuery) private var walks: [Walk]
    @State private var path: [UUID] = []

    private let calendar = Calendar.current

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if walks.isEmpty {
                    ContentUnavailableView(
                        "No walks yet", systemImage: "figure.walk",
                        description: Text("A walk shows up here once the belt starts moving.")
                    )
                } else {
                    list
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { id in
                if let walk = walks.first(where: { $0.id == id }) {
                    WalkDetailView(walk: walk, units: units, zones: zones)
                }
            }
        }
    }

    private var list: some View {
        // Redrawn each minute so "Today" moves on at midnight while the window is open.
        TimelineView(.everyMinute) { context in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(HistoryGrouping.byDay(walks.map(\.row), calendar: calendar), id: \.day) { section in
                        Text(WalkFormat.dayHeading(section, now: context.date, calendar: calendar, units: units))
                            .font(.system(size: 11))
                            .tracking(0.3)
                            .textCase(.uppercase)
                            .foregroundStyle(.secondary)
                            .padding(.top, 10)
                            .padding(.bottom, -2)
                        ForEach(section.walks, id: \.id) { walk in
                            card(walk)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
    }

    /// One walk: the distance in large text, the start time, duration, steps and heart rate under it, and Copy.
    /// The walk in progress also gets an "In progress" badge.
    private func card(_ walk: WalkRow) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(units.formatDistance(meters: walk.distanceMeters)) \(units.distanceLabel)")
                        .font(.system(size: 19, weight: .semibold))
                        .monospacedDigit()
                    if walk.isInProgress {
                        InProgressBadge()
                    }
                }
                Text(WalkFormat.walkSummary(walk, timeZone: calendar.timeZone))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            CopyButton(text: WalkFormat.copyText(distanceMeters: walk.distanceMeters, units: units))
                .controlSize(.small)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 11)
        .background(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onTapGesture { path.append(walk.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { path.append(walk.id) }
    }
}
