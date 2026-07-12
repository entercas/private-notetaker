import SwiftUI

public struct SessionListView: View {
    @StateObject private var store = SessionStore()

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if store.sessions.isEmpty {
                    ContentUnavailableView(
                        "No Recordings",
                        systemImage: "mic.slash",
                        description: Text("Tap Record to capture your first session.")
                    )
                } else {
                    List {
                        ForEach(store.sessions) { session in
                            SessionRowView(session: session)
                        }
                        .onDelete(perform: delete)
                    }
                }
            }
            .navigationTitle("Sessions")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        RecordingView(store: store)
                    } label: {
                        Label("Record", systemImage: "record.circle")
                    }
                }
            }
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            store.delete(store.sessions[index])
        }
    }
}

struct SessionRowView: View {
    let session: RecordingSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.title)
                .font(.headline)
            HStack {
                Text(session.createdAt.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text(Self.durationString(session.duration))
                    .monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private static func durationString(_ interval: TimeInterval) -> String {
        Duration.seconds(interval).formatted(.time(pattern: .minuteSecond))
    }
}
