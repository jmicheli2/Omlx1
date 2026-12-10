//
//  ContentView.swift
//  Omlx1
//
//  Created by Jacques Micheli on 06/12/2026.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Query private var items: [Item]
    @State private var coordinator = WorkCoordinator()

    var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                // iPhone: NavigationSplitView collapses to a sidebar-only stack
                // and the detail column is unreachable, so the demo gets its
                // own navigation entry point in the list instead.
                NavigationStack {
                    sidebar
                }
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    concurrencyDemo
                }
            }
        }
    }

    private var sidebar: some View {
        List {
            Section("Demo") {
                NavigationLink {
                    StaffLineView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Music Score")
                            Text("A five-line staff with the A–G scale")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "music.staff")
                            .foregroundStyle(.purple)
                    }
                }

                // On compact width there is no detail column, so the demo
                // gets its own entry point in the list.
                NavigationLink {
                    concurrencyDemo
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Swift 6 Strict Concurrency")
                            Text("Actors, cancellation, live progress")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "cpu")
                            .foregroundStyle(.blue)
                    }
                }

                NavigationLink {
                    VoiceMemosView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Voice Memos")
                            Text("Record, play back, and delete memos")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "mic.fill")
                            .foregroundStyle(.red)
                    }
                }

                NavigationLink {
                    MoviesView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Movies")
                            Text("Record, play back, and delete movies")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "video")
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Saved Items") {
                if items.isEmpty {
                    Text("Nothing saved yet. Tap + to add an item.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        NavigationLink {
                            itemDetail(item)
                        } label: {
                            Label(item.timestamp.formatted(date: .abbreviated, time: .shortened),
                                  systemImage: "clock")
                        }
                    }
                    .onDelete(perform: deleteItems)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Omlx1")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                EditButton()
            }
            ToolbarItem {
                Button(action: addItem) {
                    Label("Add Item", systemImage: "plus")
                }
            }
        }
    }

    private func itemDetail(_ item: Item) -> some View {
        Text("Item saved at \(item.timestamp.formatted(date: .abbreviated, time: .standard))")
            .navigationTitle("Item")
    }

    // MARK: - Swift 6 strict-concurrency demo

    private var concurrencyDemo: some View {
        VStack(spacing: 24) {
            GroupBox("Live Diagnostics") {
                diagnostics
                    .padding(.vertical, 6)
            }

            HStack(spacing: 12) {
                Button {
                    // The closure hops into async land; WorkCoordinator and
                    // WorkEngine are isolated, so no data is shared unsafely.
                    Task { await coordinator.start() }
                } label: {
                    if coordinator.isRunning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Run Background Batch", systemImage: "play.fill")
                    }
                }
                .disabled(coordinator.isRunning)

                Button(role: .cancel) {
                    coordinator.cancel()
                } label: {
                    Label("Cancel", systemImage: "stop.fill")
                }
                .disabled(!coordinator.isRunning)
            }
        }
        .padding()
        .navigationTitle("Concurrency Demo")
    }

    // MARK: - Runtime diagnostics

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 10) {
            statusLine

            ProgressView(value: Double(coordinator.progressCount),
                         total: Double(coordinator.target))

            LabeledContent("Progress",
                           value: "\(coordinator.progressCount) / \(coordinator.target)")

            if let report = coordinator.report {
                LabeledContent("Started",
                               value: report.startedAt.formatted(date: .omitted, time: .standard))
                LabeledContent("Finished",
                               value: report.finishedAt.formatted(date: .omitted, time: .standard))
                LabeledContent("Elapsed",
                               value: String(format: "%.2f s",
                                             report.finishedAt.timeIntervalSince(report.startedAt)))
            } else {
                Text("Run a batch to collect timing diagnostics.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch coordinator.status {
        case .idle:
            Label("Idle — not started", systemImage: "moon")
                .foregroundStyle(.secondary)
        case .running:
            Label("Running on the WorkEngine actor…", systemImage: "bolt.fill")
                .foregroundStyle(.blue)
        case .completed(let count):
            Label("Completed — \(count) work units", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .cancelled(let count):
            Label("Cancelled after \(count) work units", systemImage: "xmark.octagon.fill")
                .foregroundStyle(.orange)
        }
    }

    private func addItem() {
        withAnimation {
            let newItem = Item(timestamp: Date())
            modelContext.insert(newItem)
        }
    }

    private func deleteItems(offsets: IndexSet) {
        withAnimation {
            for index in offsets {
                modelContext.delete(items[index])
            }
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Item.self, inMemory: true)
}
