import SwiftUI

struct FeedView: View {
    var model: AppModel
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let problem = model.connectionProblem {
                        Label(problem, systemImage: "wifi.exclamationmark")
                            .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                    if let me = model.me, me.source == nil || me.problem != nil {
                        ConnectCard(model: model, problem: me.problem)
                    }
                    ForEach(model.others) { PersonCard(model: model, person: $0) }
                    if let feed = model.feed {
                        if model.others.isEmpty { InviteCard(code: feed.code) }
                        if let me = model.me, me.source != nil, me.problem == nil {
                            PersonCard(model: model, person: me).padding(.top, 12)
                        }
                    } else if model.connectionProblem == nil {
                        ProgressView().padding(.top, 80)
                    }
                }
                .padding(16)
            }
            .refreshable { await model.refresh() }
            .background(Color.paper)
            .navigationTitle("Overheard")
            .toolbar {
                Button("Settings", systemImage: "gearshape") { showSettings = true }
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView(model: model) }
    }
}

struct PersonCard: View {
    var model: AppModel
    var person: Person
    @Environment(\.openURL) private var openURL

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            card(now: context.date)
        }
    }

    @ViewBuilder private func card(now: Date) -> some View {
        let reading = model.reading(person)
        let live = reading?.isLive(at: now) ?? false
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(person.me ? "You" : person.name).font(.headline)
                Spacer()
                if live {
                    Text("● Now").foregroundStyle(Color.live).fontWeight(.semibold)
                } else if let reading {
                    Text(HeardText.ago(reading.heardAt, now: now)).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)

            if let reading {
                Button { if let url = reading.song.url { openURL(url) } } label: {
                    HStack(spacing: 14) {
                        RemoteCover(url: reading.song.artwork, size: live ? 84 : 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reading.song.title).font(live ? .title3.weight(.semibold) : .body.weight(.semibold))
                                .lineLimit(2)
                            Text(reading.song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            if reading.song.url != nil, let source = person.source {
                                Text("Open in \(source.name)").font(.caption).foregroundStyle(Color.tomato).padding(.top, 2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(reading.song.url == nil)
                if live, let progress = reading.progress(at: now) {
                    ProgressView(value: progress).tint(Color.ink).accessibilityLabel("Song progress")
                }
                if !person.me { pinButton }
            } else {
                Text(emptyText).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color.card, in: .rect(cornerRadius: 18))
    }

    private var pinButton: some View {
        let pinned = model.pinnedID == person.id
        return Button {
            Task { if pinned { await model.unpin() } else { await model.pin(person) } }
        } label: {
            Label(pinned ? "Remove from Lock Screen" : "Show on Lock Screen",
                  systemImage: pinned ? "lock.slash" : "lock.iphone")
        }
        .font(.subheadline).buttonStyle(.bordered).controlSize(.small)
    }

    private var emptyText: String {
        if person.paused { return person.me ? "You've paused sharing." : "Sharing is paused." }
        if person.source == nil { return "Hasn't connected a music service yet." }
        return "Nothing played today."
    }
}

struct RemoteCover: View {
    var url: URL?
    var size: CGFloat
    @State private var data: Data?

    var body: some View {
        Cover(data: data, size: size)
            .task(id: url) {
                data = nil
                data = await API.image(url)
            }
    }
}

struct InviteCard: View {
    var code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Invite your friends").font(.headline)
            Text("They install Overheard and enter this code.").font(.subheadline).foregroundStyle(.secondary)
            Text(code).font(.title.monospaced().bold()).textSelection(.enabled)
            ShareLink("Share code", item: "Join my group on Overheard. The code is \(code).")
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.card, in: .rect(cornerRadius: 18))
    }
}
